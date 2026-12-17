import Foundation
import Testing
@testable import MonaryoSwift

private let annual = "com.acme.premium.annual"
private let userID = "user_42"

/// Yanıtlarını imzalayan, satın alma ucu kapatılabilen sahte sunucu.
private final class FakeServer: @unchecked Sendable {
    enum Purchases { case offline, status(Int, String), ok }

    private let lock = NSLock()
    private var purchases = Purchases.offline
    private var isDown = false
    private var mapJSON: String?
    private var signed = true
    let signer = TestSigner()
    let clock: TestClock

    init(clock: TestClock, map: String? = FakeServer.map()) {
        self.clock = clock
        mapJSON = map
    }

    static func map(environment: String = "production", product: String = annual, store: String = "apple", extra: String = "", max: Int = 259_200) -> String {
        #"{ "environment": "\#(environment)", "maxAccessSeconds": \#(max), "products": [{ "store": "\#(store)", "productId": "\#(product)", "entitlements": ["premium"]\#(extra) }] }"#
    }

    func setPurchases(_ value: Purchases) { lock.withLock { purchases = value } }
    func setDown(_ value: Bool) { lock.withLock { isDown = value } }
    func setMap(_ value: String?, signed: Bool = true) { lock.withLock { mapJSON = value; self.signed = signed } }

    func handle(_ request: HTTPRequest) throws -> HTTPResponse {
        let (purchases, isDown, map, signed) = lock.withLock { (self.purchases, self.isDown, mapJSON, self.signed) }
        if isDown { throw URLError(.notConnectedToInternet) }
        var status = 200
        var body = Fixtures.subscriber(appUserID: userID)
        switch request.url.path {
        case "/sdk/v1/offerings":
            body = #"{ "currentOfferingId": null, "offerings": []\#(map.map { #", "productEntitlements": \#($0)"# } ?? "") }"#
            if !signed { return .json(200, body) }
        case "/sdk/v1/purchases":
            switch purchases {
            case .offline: throw URLError(.notConnectedToInternet)
            case .status(let code, let error): (status, body) = (code, Fixtures.errorBody(status: code, code: error))
            case .ok: body = Fixtures.subscriber(appUserID: userID, premiumActive: true)
            }
        case let path where path.hasSuffix("/identify"):
            body = Fixtures.subscriber(appUserID: userID, extra: #", "created": true"#)
        default: break
        }
        return signer.respond(to: request, status: status, body: body, at: clock.now)
    }
}

private func verified(
    _ clock: TestClock,
    for user: String = userID,
    _ change: (inout StoreTransactionDetails) -> Void = { _ in }
) -> StoreTransactionDetails {
    var details = StoreTransactionDetails(
        environment: .production,
        purchasedAt: clock.now,
        expiresAt: clock.now.addingTimeInterval(365 * 86_400),
        appAccountToken: AppAccountToken.derive(appUserID: user)
    )
    change(&details)
    return details
}

private func package() -> Package {
    Package(identifier: "$annual", offeringIdentifier: "default", storeProduct: FakeStore.defaultProducts[0])
}

private func makeEnv(
    _ server: FakeServer,
    user: String? = userID,
    mode: EntitlementVerificationMode = .informational,
    offline: Bool? = nil,
    observer: Bool = false,
    observeUpdates: Bool = false,
    store: InMemoryKeyValueStore = InMemoryKeyValueStore(),
    unfinished: [(id: String, productID: String)] = []
) throws -> TestEnvironment {
    let env = try makeEnvironment(
        appUserID: user, keyValueStore: store, observeUpdates: observeUpdates, clock: server.clock, entitlementVerification: mode,
        signingPublicKeys: [server.signer.publicKeyBase64], observerMode: observer, offlinePurchaseAccess: offline,
        unfinished: unfinished, handler: { try server.handle($0) }
    )
    env.store.setVerifiedDetails(verified(server.clock))
    return env
}

@Suite("Sunucuya ulaşılamazken satın alma (sözleşme 7.7)")
struct ProvisionalAccessTests {
    private func failedPurchase(_ env: TestEnvironment) async -> MonaryoError? {
        do {
            _ = try await env.monaryo.purchase(package: package())
            return nil
        } catch {
            return error as? MonaryoError
        }
    }

    @Test("Ağ yokken satın alma geçici hak açar; işlem bitirilmez ve tamamlandı olayı yazılmaz")
    func grantsOffline() async throws {
        let server = FakeServer(clock: TestClock())
        let env = try makeEnv(server)
        _ = try await env.monaryo.offerings()
        server.setDown(true)
        var stream = env.monaryo.customerInfoStream.makeAsyncIterator()

        let result = try await env.monaryo.purchase(package: package())
        let premium = try #require(result.customerInfo.entitlements["premium"])
        #expect(premium.isActive && premium.isProvisional && !premium.willRenew && !premium.isSandbox)
        #expect(premium.productID == annual)
        #expect(premium.expiresAt == server.clock.now.addingTimeInterval(259_200))
        #expect(result.customerInfo.hasProvisionalEntitlements)
        #expect(result.customerInfo.verification == .notRequested)
        #expect(env.store.finishedIDs.isEmpty)
        #expect(env.queuedEvents.isEmpty)
        #expect(await stream.next()?.hasProvisionalEntitlements == true)
        #expect(try await env.monaryo.customerInfo().isEntitlementActive("premium"))
    }

    @Test("Sunucu dönünce işlem aynı gövdeyle gönderilir, sunucunun yanıtı geçer ve olay o zaman yazılır")
    func serverWinsLater() async throws {
        let server = FakeServer(clock: TestClock())
        let env = try makeEnv(server)
        _ = try await env.monaryo.offerings()
        _ = try await env.monaryo.purchase(package: package())
        env.store.setUnfinished([(id: "1000", productID: annual)])
        server.setPurchases(.ok)

        _ = try await env.monaryo.customerInfo(forceRefresh: true)
        let posts = env.transport.requests.filter { $0.url.path == "/sdk/v1/purchases" }
        #expect(posts.count >= 2)
        #expect(jsonObject(posts.first?.body) as NSDictionary == jsonObject(posts.last?.body) as NSDictionary)
        #expect(jsonObject(posts.last?.body)["presentedOfferingId"] as? String == "default")
        #expect(env.store.finishedIDs == ["1000"])
        #expect(env.queuedEvents.map(\.type) == ["purchase_completed"])
        #expect(env.queuedEvents.first?.offeringId == "default")

        // GET yanıtında hak yoktur: geçici hak bittiği için sunucunun bu yanıtı olduğu gibi döner.
        let info = try await env.monaryo.customerInfo(forceRefresh: true)
        #expect(!info.isEntitlementActive("premium") && !info.hasProvisionalEntitlements)
    }

    @Test("Sunucu sonradan reddederse hak kapanır ve aynı işlem bir daha hak açmaz")
    func rejectionRevokes() async throws {
        let server = FakeServer(clock: TestClock())
        let env = try makeEnv(server)
        _ = try await env.monaryo.offerings()
        _ = try await env.monaryo.purchase(package: package())
        env.store.setUnfinished([(id: "1000", productID: annual)])
        server.setPurchases(.status(422, "store_verification_failed"))

        let info = try await env.monaryo.customerInfo(forceRefresh: true)
        #expect(!info.isEntitlementActive("premium"))
        #expect(env.store.finishedIDs.isEmpty)
        #expect(env.queuedEvents.map(\.type) == ["purchase_failed"])
        server.setPurchases(.offline)
        #expect(await failedPurchase(env)?.code == "network_error")
    }

    @Test("5xx hak açar; 4xx, 429 ve bozuk yanıt açmaz", arguments: [
        (500, true), (503, true), (400, false), (401, false), (409, false), (422, false), (429, false), (200, false),
    ])
    func onlyServerFailures(status: Int, grants: Bool) async throws {
        let server = FakeServer(clock: TestClock())
        let env = try makeEnv(server)
        _ = try await env.monaryo.offerings()
        server.setPurchases(.status(status, "x"))
        let error = await failedPurchase(env)
        #expect((error == nil) == grants)
        #expect(try await env.monaryo.customerInfo().hasProvisionalEntitlements == grants)
    }

    @Test("Doğrulanmamış, iade edilmiş, tüketilebilir, başka hesaba ya da ortama ait işlem hak açmaz", arguments: 0..<9)
    func ineligibleTransactions(index: Int) async throws {
        let server = FakeServer(clock: TestClock())
        let env = try makeEnv(server)
        _ = try await env.monaryo.offerings()
        let clock = server.clock
        let cases: [StoreTransactionDetails?] = [
            nil,
            verified(clock) { $0.revokedAt = clock.now },
            verified(clock) { $0.isConsumable = true },
            verified(clock) { $0.isUpgraded = true },
            verified(clock) { $0.appAccountToken = nil },
            verified(clock, for: "user_43"),
            verified(clock) { $0.environment = .sandbox },
            verified(clock) { $0.environment = .xcode },
            verified(clock) { $0.expiresAt = clock.now.addingTimeInterval(-1) },
        ]
        env.store.setVerifiedDetails(cases[index])
        #expect(await failedPurchase(env)?.code == "network_error")
        #expect(try await !env.monaryo.customerInfo().hasProvisionalEntitlements)
    }

    @Test("Eşleme yoksa, imzasızsa ya da ürünü içermiyorsa hak açılmaz", arguments: 0..<5)
    func needsSignedMap(index: Int) async throws {
        let server = FakeServer(clock: TestClock())
        let env = try makeEnv(server)
        if index > 0 { _ = try await env.monaryo.offerings() }
        switch index {
        case 0: break // Teklifler hiç alınmadı.
        case 1: server.setMap(nil) // Geliştirici eşlemeyi kaldırdı; eski kayıt silinir.
        case 2: server.setMap(FakeServer.map(product: "baska"))
        case 3: server.setMap(FakeServer.map(store: "google"))
        default: server.setMap(#"{ "products": "bozuk" }"#)
        }
        if index > 0 { _ = try await env.monaryo.offerings() }
        #expect(await failedPurchase(env)?.code == "network_error")
    }

    @Test("İmzasız yanıttaki eşleme alınmaz")
    func ignoresUnsignedMap() async throws {
        let server = FakeServer(clock: TestClock())
        server.setMap(FakeServer.map(), signed: false)
        let env = try makeEnv(server)
        _ = try await env.monaryo.offerings()
        #expect(await failedPurchase(env)?.code == "network_error")
    }

    @Test("Varsayılan yalnız informational kipinde açıktır; disabled ve gözlemci kipinde hiç açılmaz")
    func toggles() async throws {
        let cases: [(EntitlementVerificationMode, Bool?, Bool)] = [
            (.informational, nil, true), (.informational, false, false), (.enforced, nil, false), (.enforced, true, true), (.disabled, true, false),
        ]
        for (mode, offline, expected) in cases {
            let server = FakeServer(clock: TestClock())
            let env = try makeEnv(server, mode: mode, offline: offline)
            _ = try await env.monaryo.offerings()
            #expect((await failedPurchase(env) == nil) == expected, "\(mode) \(String(describing: offline))")
        }
        let server = FakeServer(clock: TestClock())
        let env = try makeEnv(server, offline: true, observer: true)
        _ = try await env.monaryo.offerings()
        env.store.setEntitlements([(id: "1000", productID: annual)])
        await #expect(throws: MonaryoError.self) { try await env.monaryo.recordPurchase(transactionID: "1000") }
        #expect(try await !env.monaryo.customerInfo().hasProvisionalEntitlements)
    }

    @Test("Süre satın alma anından sayılır, yinelemeyle uzamaz ve saat geri alınınca yeniden başlamaz")
    func expires() async throws {
        let server = FakeServer(clock: TestClock())
        let env = try makeEnv(server)
        _ = try await env.monaryo.offerings()
        server.setDown(true)
        _ = try await env.monaryo.purchase(package: package())
        server.clock.advance(by: 2 * 86_400)
        #expect(try await env.monaryo.purchase(package: package()).customerInfo.isEntitlementActive("premium"))
        server.clock.advance(by: 86_400 + 1)
        #expect(await env.monaryo.cachedCustomerInfo == nil)
        #expect(await failedPurchase(env)?.code == "network_error")
        server.clock.advance(by: -2 * 86_400)
        #expect(await env.monaryo.cachedCustomerInfo == nil)
    }

    @Test("Mağaza bitişi, üründeki kısa süre ve üç günlük üst sınır uygulanır")
    func capsDuration() async throws {
        let clock = TestClock()
        for (map, storeExpiry, expected) in [
            (FakeServer.map(), 3600.0, 3600.0),
            (FakeServer.map(extra: #", "accessSeconds": 86400"#), 365 * 86_400, 86_400),
            (FakeServer.map(max: 30 * 86_400), 365 * 86_400, 259_200),
        ] {
            let server = FakeServer(clock: clock, map: map)
            let env = try makeEnv(server)
            env.store.setVerifiedDetails(verified(clock) { $0.expiresAt = clock.now.addingTimeInterval(storeExpiry) })
            _ = try await env.monaryo.offerings()
            let info = try await env.monaryo.purchase(package: package()).customerInfo
            #expect(info.entitlements["premium"]?.expiresAt == clock.now.addingTimeInterval(expected))
        }
    }

    @Test("Sunucuda etkin hak geçici hakla değişmez; mağazanın geri aldığı işlem hakkı kapatır")
    func serverEntitlementStays() async throws {
        let server = FakeServer(clock: TestClock())
        let env = try makeEnv(server)
        _ = try await env.monaryo.offerings()
        server.setPurchases(.ok)
        _ = try await env.monaryo.purchase(package: package())
        server.setDown(true)
        env.store.setOutcome(.success(id: "2000", productID: annual))
        let info = try await env.monaryo.purchase(package: package()).customerInfo
        #expect(info.entitlements["premium"]?.isProvisional == false)

        let other = FakeServer(clock: TestClock())
        let second = try makeEnv(other, observeUpdates: true)
        _ = try await second.monaryo.offerings()
        other.setDown(true)
        _ = try await second.monaryo.purchase(package: package())
        second.store.setVerifiedDetails(verified(other.clock) { $0.revokedAt = other.clock.now })
        var stream = second.monaryo.customerInfoStream.makeAsyncIterator()
        #expect(await stream.next()?.hasProvisionalEntitlements == true)
        second.store.emitUpdate(id: "1000", productID: annual)
        let monaryo = second.monaryo
        for _ in 0..<200 where await monaryo.cachedCustomerInfo != nil { try await Task.sleep(nanoseconds: 10_000_000) }
        #expect(await monaryo.cachedCustomerInfo == nil)
    }

    @Test("Geri yükleme geçici hak açmaz ve hata verir")
    func restoreStillFails() async throws {
        let server = FakeServer(clock: TestClock())
        let env = try makeEnv(server)
        _ = try await env.monaryo.offerings()
        env.store.setEntitlements([(id: "1000", productID: annual)])
        await #expect(throws: MonaryoError.self) { try await env.monaryo.restorePurchases() }
        #expect(try await !env.monaryo.customerInfo().hasProvisionalEntitlements)
    }

    @Test("Hak uygulama yeniden açılınca sürer; çıkışta silinir, anonim kullanıcının girişiyle taşınır")
    func persistsAndFollowsIdentity() async throws {
        let server = FakeServer(clock: TestClock())
        let store = InMemoryKeyValueStore()
        let env = try makeEnv(server, store: store)
        _ = try await env.monaryo.offerings()
        _ = try await env.monaryo.purchase(package: package())
        let reopened = try makeEnv(server, observeUpdates: true, store: store, unfinished: [(id: "1000", productID: annual)])
        #expect(try await reopened.monaryo.customerInfo().hasProvisionalEntitlements)
        #expect(try await !reopened.monaryo.logOut().hasProvisionalEntitlements)

        let anonymous = try makeEnv(server, user: nil)
        let anonymousID = await anonymous.monaryo.appUserID
        anonymous.store.setVerifiedDetails(verified(server.clock, for: anonymousID))
        _ = try await anonymous.monaryo.offerings()
        _ = try await anonymous.monaryo.purchase(package: package())
        #expect(try await anonymous.monaryo.logIn(userID).customerInfo.hasProvisionalEntitlements)
    }
}

@Suite("Apple Ads kaynağı (sözleşme 3.15)")
struct AppleAdsAttributionTests {
    @Test("Jeton yalnız çağrıyla, geçerli kullanıcı için gönderilir")
    func sendsToken() async throws {
        let env = try makeEnvironment(appUserID: userID, appleAdsToken: { "dG9rZW4=" }, handler: { _ in .json(202, #"{ "status": "pending" }"#) })
        #expect(env.transport.requests.isEmpty)
        #expect(try await env.monaryo.collectAppleAdsAttribution() == .pending)
        let request = try #require(env.transport.requests.first)
        #expect(request.method == "POST" && request.url.path == "/sdk/v1/subscribers/user_42/apple-ads-attribution")
        #expect(jsonObject(request.body) as NSDictionary == ["token": "dG9rZW4="])
    }

    @Test("Sonuç değerleri çözülür; jeton alınamazsa istek gönderilmez")
    func statusesAndFailure() async throws {
        for (raw, expected) in [("attributed", AppleAdsAttributionStatus.attributed), ("not_attributed", .notAttributed), ("yeni", .unknown)] {
            let env = try makeEnvironment(handler: { _ in .json(200, #"{ "status": "\#(raw)" }"#) })
            #expect(try await env.monaryo.collectAppleAdsAttribution() == expected)
        }
        let env = try makeEnvironment(
            appleAdsToken: { throw MonaryoError.client(.init(code: .appleAdsUnavailable, message: "yok")) },
            handler: { _ in .json(200, "{}") }
        )
        await #expect(throws: MonaryoError.self) { try await env.monaryo.collectAppleAdsAttribution() }
        #expect(env.transport.requests.isEmpty)
    }
}
