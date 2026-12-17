import Foundation
import Testing
@testable import MonaryoSwift

@Suite("Gözlemci kipi, plan değişimi ve yerleşimler")
struct ObserverAndPlacementTests {
    private static let annual = "com.acme.premium.annual"

    private static func subscriberHandler(_ request: HTTPRequest) -> HTTPResponse {
        .json(200, Fixtures.subscriber(appUserID: "user_1", premiumActive: true))
    }

    private func code(_ body: () async throws -> Void) async -> String? {
        do {
            try await body()
            return nil
        } catch {
            return (error as? MonaryoError)?.code
        }
    }

    // MARK: - Gözlemci kipi

    @Test func recordPurchaseReportsWithoutFinishing() async throws {
        let env = try makeEnvironment(appUserID: "user_1", observerMode: true, handler: Self.subscriberHandler)
        env.store.setEntitlements([(id: "77", productID: Self.annual)])

        let info = try await env.monaryo.recordPurchase(transactionID: "77", presentedOfferingID: "default")

        #expect(info.isEntitlementActive("premium"))
        let body = jsonObject(env.transport.requests.last?.body)
        #expect(body["signedTransaction"] as? String == "jws-77")
        #expect(body["presentedOfferingId"] as? String == "default")
        #expect(env.store.finishedIDs == [], "İşlemi bitirmek uygulamanın işidir")
    }

    @Test func observerModeSyncAndUpdatesDoNotFinish() async throws {
        let env = try makeEnvironment(appUserID: "user_1", observeUpdates: true, observerMode: true, handler: Self.subscriberHandler)
        env.store.setEntitlements([(id: "1", productID: Self.annual), (id: "2", productID: "com.acme.lifetime")])
        _ = try await env.monaryo.syncPurchases()
        env.store.emitUpdate(id: "3", productID: Self.annual)
        await waitUntil { env.transport.requests.count >= 3 }
        #expect(env.transport.requests.filter { $0.url.path == "/sdk/v1/purchases" }.count == 3)
        #expect(env.store.finishedIDs == [])
    }

    @Test func observerModeRejectsSDKPurchases() async throws {
        let env = try makeEnvironment(appUserID: "user_1", observerMode: true) { request in
            request.url.path == "/sdk/v1/offerings" ? .json(200, Fixtures.offeringsJSON) : Self.subscriberHandler(request)
        }
        let offerings = try await env.monaryo.offerings()
        let package = try #require(offerings.current?.annual)
        let purchase = await code { _ = try await env.monaryo.purchase(package: package) }
        let change = await code { _ = try await env.monaryo.changeSubscription(to: package) }
        #expect(purchase == "observer_mode_enabled")
        #expect(change == "observer_mode_enabled")
        #expect(!env.log.events.contains { $0.hasPrefix("purchase ") })
    }

    @Test func recordPurchaseMisuse() async throws {
        let normal = try makeEnvironment(appUserID: "user_1", handler: Self.subscriberHandler)
        let required = await code { _ = try await normal.monaryo.recordPurchase(transactionID: "1") }
        #expect(required == "observer_mode_required")
        #expect(normal.transport.requests.isEmpty)

        let observer = try makeEnvironment(appUserID: "user_1", observerMode: true, handler: Self.subscriberHandler)
        let missing = await code { _ = try await observer.monaryo.recordPurchase(transactionID: "yok") }
        #expect(missing == "transaction_not_found")

        let conflict = await code {
            _ = try makeEnvironment(useTestStore: true, observerMode: true, handler: Self.subscriberHandler)
        }
        #expect(conflict == "invalid_configuration")
    }

    // MARK: - Plan değişimi

    @Test func changeSubscriptionUsesStorePurchase() async throws {
        let env = try makeEnvironment(appUserID: "user_1") { request in
            request.url.path == "/sdk/v1/offerings" ? .json(200, Fixtures.offeringsJSON) : Self.subscriberHandler(request)
        }
        let offerings = try await env.monaryo.offerings()
        let package = try #require(offerings.current?.annual)
        let result = try await env.monaryo.changeSubscription(to: package)
        #expect(result.productIdentifier == Self.annual)
        #expect(env.store.finishedIDs == ["1000"])
    }

    // MARK: - Yerleşim

    private static func placementOfferings(_ placement: String, offering: String) -> String {
        """
        { "currentOfferingId": "\(offering)", "offerings": [ { "identifier": "\(offering)", "packages": [
          { "identifier": "$annual", "platformProductIds": { "apple": "\(annual)" } } ],
          "paywall": { "id": "pw_\(offering)", "version": 2, "placement": "\(placement)", "document": { "schemaVersion": 1 } } } ] }
        """
    }

    private static func query(_ request: HTTPRequest) -> String? {
        URLComponents(url: request.url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "placement" }?.value
    }

    @Test func placementIsRequestedAndCachedSeparately() async throws {
        let offline = OfflineSwitch()
        let env = try makeEnvironment(appUserID: "user_1") { request in
            guard !offline.isOn else { throw URLError(.notConnectedToInternet) }
            switch Self.query(request) {
            case "ayarlar & profil": return .json(200, Self.placementOfferings("ayarlar & profil", offering: "settings"))
            case nil: return .json(200, Fixtures.offeringsJSON)
            default: return .json(200, Self.placementOfferings("onboarding", offering: "welcome"))
            }
        }
        let settings = try await env.monaryo.offerings(placement: "ayarlar & profil")
        #expect(settings.current?.paywall?.placement == "ayarlar & profil")
        #expect(settings.current?.paywall?.id == "pw_settings")
        _ = try await env.monaryo.offerings(placement: "onboarding")
        _ = try await env.monaryo.offerings()

        offline.isOn = true
        let cachedSettings = try await env.monaryo.offerings(placement: "ayarlar & profil")
        let cachedOnboarding = try await env.monaryo.offerings(placement: "onboarding")
        let cachedDefault = try await env.monaryo.offerings()
        #expect(cachedSettings.current?.identifier == "settings")
        #expect(cachedOnboarding.current?.identifier == "welcome")
        #expect(cachedDefault.current?.identifier == "default")
        #expect(cachedDefault.current?.paywall?.placement == nil)
        // Hiç yüklenmemiş yerleşim başka yerleşimin kaydına düşmez.
        let unknown = await code { _ = try await env.monaryo.offerings(placement: "yeni") }
        #expect(unknown == "network_error")

        offline.isOn = false
        env.transport.setHandler { _ in .json(200, Fixtures.subscriber(appUserID: "x")) }
        _ = try await env.monaryo.logOut()
        #expect(env.keyValueStore.data(forKey: OfferingsCache.storageKey + ".placement.onboarding") == nil)
        #expect(env.keyValueStore.data(forKey: OfferingsCache.placementsKey) == nil)
    }

    @Test func blankPlacementIsRejected() async throws {
        let env = try makeEnvironment(handler: Self.subscriberHandler)
        let blank = await code { _ = try await env.monaryo.offerings(placement: "  ") }
        #expect(blank == "validation_failed")
        #expect(env.transport.requests.isEmpty)
    }

    @Test func placementCacheIsBounded() {
        let store = InMemoryKeyValueStore()
        let cache = OfferingsCache(store: store)
        let response = OfferingsResponse(currentOfferingId: nil, offerings: [], experiment: nil)
        for index in 0...OfferingsCache.maxPlacements {
            cache.save(response, for: "u", placement: "p\(index)", at: Date())
        }
        #expect(cache.load(for: "u", placement: "p0") == nil)
        #expect(cache.load(for: "u", placement: "p\(OfferingsCache.maxPlacements)") != nil)
    }

    @Test func paywallEventCarriesPlacementOnlyWhenServerSentIt() async throws {
        let env = try makeEnvironment(appUserID: "user_1") { request in
            if request.url.path == "/sdk/v1/events" { return .json(200, #"{ "accepted": 1, "duplicates": 0 }"#) }
            return .json(200, Self.placementOfferings("onboarding", offering: "welcome"))
        }
        let offerings = try await env.monaryo.offerings(placement: "onboarding")
        let offering = try #require(offerings.current)
        let paywall = try #require(offering.paywall)
        await env.monaryo.trackPaywallEvent(PaywallEventDraft(type: .impression, offering: offering, paywall: paywall))
        let old = PaywallInfo(id: "p", version: 1, experimentId: nil, variant: nil, rawDocument: .null)
        await env.monaryo.trackPaywallEvent(PaywallEventDraft(type: .impression, offering: offering, paywall: old))

        let events = env.transport.requests.filter { $0.url.path == "/sdk/v1/events" }
            .compactMap { (jsonObject($0.body)["events"] as? [[String: Any]])?.first }
        #expect(events.count == 2)
        #expect(events.first?["placement"] as? String == "onboarding")
        #expect(events.first?["paywallId"] as? String == "pw_welcome")
        #expect(events.last?["placement"] == nil)
    }

    @MainActor @Test func placementPaywallLoad() async throws {
        let env = try makeEnvironment(appUserID: "user_1") { _ in
            .json(200, #"{ "currentOfferingId": null, "offerings": [] }"#)
        }
        guard case .failure(let error)? = await PlacementPaywallView.load("onboarding", from: env.monaryo) else {
            Issue.record("Teklifi olmayan yerleşim hata vermeli")
            return
        }
        #expect(error.code == "paywall_unavailable")
    }
}

private final class OfflineSwitch: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isOn: Bool {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}
