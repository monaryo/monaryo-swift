import Foundation
import Testing
@testable import MonaryoSwift

@Suite("Tekliflerde paywall, deney ve önbellek")
struct PaywallOfferingsTests {
    @Test("Paywall ve deney alanları olan yanıt çözülür")
    func decodesPaywallAndExperiment() async throws {
        let env = try makeEnvironment(appUserID: "user_42", products: PaywallFixtures.products) { _ in
            .json(200, PaywallFixtures.offeringsJSON())
        }
        let offerings = try await env.monaryo.offerings()
        #expect(offerings.experiment == OfferingsExperiment(id: "5f0c", variant: "b"))
        let current = try #require(offerings.current)
        #expect(current.availablePackages.map(\.identifier) == ["$annual", "$monthly"])
        let paywall = try #require(current.paywall)
        #expect(paywall.id == "default")
        #expect(paywall.version == 3)
        #expect(paywall.experimentId == "5f0c")
        #expect(paywall.variant == "b")
        #expect(paywall.isSupported)
        #expect(try paywall.document().defaultLocale == "tr")
        try current.validatePaywall()
    }

    @Test("Deneye atanmamış abonede deney alanları gelmez")
    func decodesPaywallWithoutExperiment() async throws {
        let env = try makeEnvironment(appUserID: "user_42", products: PaywallFixtures.products) { _ in
            .json(200, PaywallFixtures.offeringsJSON(experiment: false))
        }
        let offerings = try await env.monaryo.offerings()
        #expect(offerings.experiment == nil)
        let paywall = try #require(offerings.current?.paywall)
        #expect(paywall.experimentId == nil)
        #expect(paywall.variant == nil)
    }

    @Test("Paywall alanı olmayan (eski) yanıtta davranış değişmez")
    func decodesWithoutPaywall() async throws {
        let env = try makeEnvironment(appUserID: "user_42") { _ in .json(200, Fixtures.offeringsJSON) }
        let offerings = try await env.monaryo.offerings()
        #expect(offerings.experiment == nil)
        let current = try #require(offerings.current)
        #expect(current.paywall == nil)
        #expect(current.availablePackages.map(\.identifier) == ["$annual"])
    }

    @Test("Desteklenmeyen şemalı paywall teklifleri bozmaz; paywall çizilemez olarak işaretlenir")
    func unsupportedSchemaKeepsOfferings() async throws {
        let document = #"{ "schemaVersion": 2, "layout": { "kind": "carousel" } }"#
        let env = try makeEnvironment(appUserID: "user_42", products: PaywallFixtures.products) { _ in
            .json(200, PaywallFixtures.offeringsJSON(document: document))
        }
        let offerings = try await env.monaryo.offerings()
        let current = try #require(offerings.current)
        #expect(current.availablePackages.count == 2)
        let paywall = try #require(current.paywall)
        #expect(!paywall.isSupported)
        #expect(throws: MonaryoError.unsupportedPaywallSchema(version: 2)) { try current.validatePaywall() }
    }

    @Test("country ve appVersion sorgu parametreleri gönderilir")
    func sendsCountryAndAppVersion() async throws {
        let context = DeviceContext(countryCode: "TR", appVersion: "1.4.0", preferredLanguage: "tr-TR")
        let env = try makeEnvironment(appUserID: "user_42", deviceContext: context) { _ in .json(200, Fixtures.offeringsJSON) }
        _ = try await env.monaryo.offerings()
        let request = try #require(env.transport.requests.first)
        #expect(request.url.absoluteString == "https://api.test.monaryo.com/sdk/v1/offerings?appUserId=user_42&country=TR&appVersion=1.4.0")
    }

    @Test("Bilinmeyen country ve appVersion gönderilmez")
    func omitsUnknownContext() async throws {
        let context = DeviceContext(countryCode: nil, appVersion: "2.0 beta", preferredLanguage: nil)
        let env = try makeEnvironment(appUserID: "user_42", deviceContext: context) { _ in .json(200, Fixtures.offeringsJSON) }
        _ = try await env.monaryo.offerings()
        let request = try #require(env.transport.requests.first)
        #expect(request.url.absoluteString == "https://api.test.monaryo.com/sdk/v1/offerings?appUserId=user_42&appVersion=2.0%20beta")
    }

    @Test("Bölge kodu yalnız iki harfliyse alpha-2 olarak kabul edilir")
    func normalizesCountry() {
        #expect(DeviceContext.normalizedCountry("tr") == "TR")
        #expect(DeviceContext.normalizedCountry("US") == "US")
        #expect(DeviceContext.normalizedCountry("001") == nil)
        #expect(DeviceContext.normalizedCountry("TUR") == nil)
        #expect(DeviceContext.normalizedCountry(nil) == nil)
        #expect(DeviceContext.normalizedLanguageTag("pt_BR") == "pt-BR")
    }

    @Test("Ağ yoksa son başarılı yanıt (paywall belgesiyle) önbellekten döner", arguments: [
        Result<HTTPResponse, URLError>.failure(URLError(.notConnectedToInternet)),
        .success(.json(503, Fixtures.errorBody(status: 503, code: "store_unavailable"))),
    ])
    func fallsBackToCache(failure: Result<HTTPResponse, URLError>) async throws {
        let queue = ResponseQueue([.success(.json(200, PaywallFixtures.offeringsJSON())), failure])
        let env = try makeEnvironment(appUserID: "user_42", products: PaywallFixtures.products) { _ in try queue.next() }
        _ = try await env.monaryo.offerings()

        let cached = try await env.monaryo.offerings()
        let current = try #require(cached.current)
        #expect(current.paywall?.version == 3)
        #expect(cached.experiment?.variant == "b")
        try current.validatePaywall()
    }

    @Test("Önbellek yoksa ağ hatası fırlatılır")
    func throwsWithoutCache() async throws {
        let env = try makeEnvironment(appUserID: "user_42") { _ in throw URLError(.notConnectedToInternet) }
        await #expect(throws: MonaryoError.network(URLError(.notConnectedToInternet))) {
            _ = try await env.monaryo.offerings()
        }
    }

    @Test("Kalıcı hatada (4xx) önbelleğe düşülmez")
    func doesNotFallBackOnClientError() async throws {
        let queue = ResponseQueue([
            .success(.json(200, PaywallFixtures.offeringsJSON())),
            .success(.json(401, Fixtures.errorBody(status: 401, code: "invalid_api_key"))),
        ])
        let env = try makeEnvironment(appUserID: "user_42", products: PaywallFixtures.products) { _ in try queue.next() }
        _ = try await env.monaryo.offerings()
        await #expect(throws: MonaryoError.self) { _ = try await env.monaryo.offerings() }
    }

    @Test("Başka kullanıcının önbelleği kullanılmaz; çıkışta önbellek silinir")
    func cacheIsPerUser() async throws {
        let store = InMemoryKeyValueStore()
        let first = try makeEnvironment(appUserID: "user_42", keyValueStore: store, products: PaywallFixtures.products) { _ in
            .json(200, PaywallFixtures.offeringsJSON())
        }
        _ = try await first.monaryo.offerings()
        #expect(OfferingsCache(store: store).load(for: "user_42") != nil)

        let second = try makeEnvironment(appUserID: "user_7", keyValueStore: store) { _ in throw URLError(.notConnectedToInternet) }
        await #expect(throws: MonaryoError.self) { _ = try await second.monaryo.offerings() }

        first.transport.setHandler { request in
            .json(200, Fixtures.subscriber(appUserID: "x"))
        }
        _ = try? await first.monaryo.logOut()
        #expect(store.data(forKey: OfferingsCache.storageKey) == nil)
    }
}
