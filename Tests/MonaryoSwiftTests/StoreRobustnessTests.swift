import Foundation
import StoreKit
import Testing
@testable import MonaryoSwift

private let annualProductID = "com.acme.premium.annual"

private func annualPackage() -> Package {
    Package(identifier: "$annual", offeringIdentifier: "default", storeProduct: FakeStore.defaultProducts[0])
}

private func subscriberResponse(_ request: HTTPRequest) -> HTTPResponse {
    .json(200, Fixtures.subscriber(appUserID: "user_42", premiumActive: true))
}

private func caughtError(_ body: () async throws -> Void) async -> MonaryoError? {
    do {
        try await body()
        return nil
    } catch {
        return error as? MonaryoError
    }
}

/// Eşzamanlı erişilebilen değer kutusu.
private final class Box<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value

    init(_ value: Value) { stored = value }

    var value: Value {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }

    func update(_ body: (inout Value) -> Void) {
        lock.withLock { body(&stored) }
    }
}

// MARK: - PurchaseIntent

@Suite("App Store'dan başlatılan satın alma (PurchaseIntent)")
struct PurchaseIntentTests {
    private var intent: StorePurchaseIntent { StorePurchaseIntent(storeProduct: FakeStore.defaultProducts[0]) }

    @Test("Varsayılan: SDK satın almayı tamamlar, Monaryo'ya bildirir, işlemi bitirir ve paywall'suz olay yazar")
    func purchasesByDefault() async throws {
        let env = try makeEnvironment(appUserID: "user_42", observeUpdates: true, handler: subscriberResponse)
        var iterator = env.monaryo.customerInfoStream.makeAsyncIterator()
        env.store.emitIntent(intent)

        let info = await iterator.next()
        #expect(info?.isEntitlementActive("premium") == true)
        let store = env.store
        let keyValueStore = env.keyValueStore
        await waitUntil { store.finishedIDs == ["1000"] && !PaywallEventQueue(store: keyValueStore).load().isEmpty }

        #expect(env.log.events == ["purchase \(annualProductID)", "http POST /sdk/v1/purchases", "finish 1000"])
        #expect(env.store.receivedOptions == [
            StorePurchaseOptions(appAccountToken: AppAccountToken.derive(appUserID: "user_42"), offer: nil),
        ])
        let body = jsonObject(env.transport.requests.first?.body)
        #expect(body["presentedOfferingId"] == nil)
        #expect(body["priceMicros"] as? Int == 59_990_000)

        let event = try #require(env.queuedEvents.first)
        #expect(event.type == "purchase_completed")
        #expect(event.productId == annualProductID)
        #expect(event.offeringId == nil)
        #expect(event.packageId == nil)
    }

    @Test("Uygulama erteleyebilir ve sonra purchase(intent:) ile kendisi başlatır")
    func deferredByHandler() async throws {
        let received = Box<[StorePurchaseIntent]>([])
        let env = try makeEnvironment(
            appUserID: "user_42",
            observeUpdates: true,
            purchaseIntentHandler: { intent in
                received.update { $0.append(intent) }
                return .deferPurchase
            },
            handler: subscriberResponse
        )
        env.store.emitIntent(intent)
        await waitUntil { received.value.count == 1 }
        try await Task.sleep(nanoseconds: 30_000_000)
        #expect(env.log.events.isEmpty, "Ertelenen satın alma kendiliğinden başlamaz")
        #expect(env.queuedEvents.isEmpty)

        let deferred = try #require(received.value.first)
        #expect(deferred.productIdentifier == annualProductID)
        #expect(deferred.id == annualProductID)
        let result = try await env.monaryo.purchase(intent: deferred)

        #expect(result.productIdentifier == annualProductID)
        #expect(env.store.finishedIDs == ["1000"])
        #expect(env.queuedEvents.map(\.type) == ["purchase_completed"])
    }

    @Test("Geri çağrı purchaseNow dönerse SDK satın alır; vazgeçme olay olarak yazılır")
    func handlerAllowsPurchase() async throws {
        let env = try makeEnvironment(
            appUserID: "user_42",
            observeUpdates: true,
            purchaseIntentHandler: { _ in .purchaseNow },
            handler: subscriberResponse
        )
        env.store.setOutcome(.cancelled)
        env.store.emitIntent(intent)
        let keyValueStore = env.keyValueStore
        await waitUntil { !PaywallEventQueue(store: keyValueStore).load().isEmpty }

        #expect(env.queuedEvents.map(\.type) == ["purchase_cancelled"])
        #expect(env.transport.requests.isEmpty)
    }

    @Test("App Store'un seçtirdiği win-back teklifi satın almaya uygulanır; liste fiyatı gönderilmez")
    func appliesWinBackOffer() async throws {
        let env = try makeEnvironment(appUserID: "user_42", handler: subscriberResponse)
        let intent = StorePurchaseIntent(storeProduct: FakeStore.defaultProducts[0], winBackOfferIdentifier: "winback_1")
        _ = try await env.monaryo.purchase(intent: intent)

        #expect(env.store.receivedOptions.first?.offer == .winBack(offerID: "winback_1"))
        #expect(jsonObject(env.transport.requests.first?.body)["priceMicros"] == nil)
    }

    @Test("Gözlemci kipinde SDK bu satın almaları dinlemez ve purchase(intent:) reddedilir")
    func observerModeIgnoresIntents() async throws {
        let env = try makeEnvironment(appUserID: "user_42", observeUpdates: true, observerMode: true, handler: subscriberResponse)
        env.store.emitIntent(intent)
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(env.log.events.isEmpty)

        let error = await caughtError { _ = try await env.monaryo.purchase(intent: intent) }
        #expect(error?.code == "observer_mode_enabled")
    }
}

// MARK: - AppStore.sync

@Suite("Geri yükleme ve AppStore.sync()")
struct RestoreSyncTests {
    @Test("Varsayılan kapalı: AppStore.sync çağrılmaz")
    func offByDefault() async throws {
        let env = try makeEnvironment(appUserID: "user_42", handler: subscriberResponse)
        env.store.setEntitlements([(id: "t1", productID: annualProductID)])
        _ = try await env.monaryo.restorePurchases()
        _ = try await env.monaryo.restorePurchases(syncWithAppStore: false)
        #expect(env.store.syncCallCount == 0)
    }

    @Test("Açıkken önce eşitlenir, sonra işlemler bildirilir")
    func syncsFirst() async throws {
        let env = try makeEnvironment(appUserID: "user_42", handler: subscriberResponse)
        env.store.setEntitlements([(id: "t1", productID: annualProductID)])
        let info = try await env.monaryo.restorePurchases(syncWithAppStore: true)

        #expect(info.isEntitlementActive("premium"))
        #expect(env.log.events == ["sync", "http POST /sdk/v1/purchases", "finish t1"])
    }

    @Test("Kullanıcı parola ekranını kapatırsa purchaseCancelled; mağaza hatası nedeniyle birlikte iletilir")
    func syncFailures() async throws {
        let env = try makeEnvironment(appUserID: "user_42", handler: subscriberResponse)
        env.store.setEntitlements([(id: "t1", productID: annualProductID)])

        env.store.setSyncResult(.failure(StoreKitError.userCancelled))
        #expect(await caughtError { _ = try await env.monaryo.restorePurchases(syncWithAppStore: true) } == .purchaseCancelled)

        env.store.setSyncResult(.failure(StoreKitError.networkError(URLError(.timedOut))))
        let error = await caughtError { _ = try await env.monaryo.restorePurchases(syncWithAppStore: true) }
        #expect(error?.code == "store_error")
        #expect(error?.failureReason == "network_error")

        #expect(env.transport.requests.isEmpty, "Eşitleme başarısızsa işlemler bildirilmez")
        #expect(env.queuedEvents.map(\.type) == ["restore_failed", "restore_failed"])
        #expect(env.queuedEvents.map(\.errorCode) == ["cancelled", "network_error"])
        #expect(env.queuedEvents.map(\.storeCode) == [nil, "StoreKitError.networkError"])
    }

    @Test("Test Store'da ve gözlemci kipindeki syncPurchases çağrısında mağaza eşitlenmez")
    func notUsedElsewhere() async throws {
        let testStore = try makeEnvironment(appUserID: "user_42", useTestStore: true, handler: subscriberResponse)
        _ = try await testStore.monaryo.restorePurchases(syncWithAppStore: true)
        #expect(testStore.store.syncCallCount == 0)

        let observer = try makeEnvironment(appUserID: "user_42", observerMode: true, handler: subscriberResponse)
        _ = try await observer.monaryo.syncPurchases()
        #expect(observer.store.syncCallCount == 0)
    }
}

// MARK: - Yeniden deneme ve bitirilmemiş işlemler

@Suite("Satın alma bildiriminde sağlamlık")
struct PurchaseRobustnessTests {
    @Test("POST /purchases geçici ağ hatasında aynı Idempotency-Key ile yeniden denenir")
    func retriesTransientNetworkErrors() async throws {
        let attempts = Counter()
        let env = try makeEnvironment(appUserID: "user_42") { request in
            switch attempts.increment() {
            case 1: throw URLError(.timedOut)
            case 2: throw URLError(.networkConnectionLost)
            default: return subscriberResponse(request)
            }
        }
        env.store.setOutcome(.success(id: "2000000123", productID: annualProductID))

        let result = try await env.monaryo.purchase(package: annualPackage())

        #expect(result.customerInfo.isEntitlementActive("premium"))
        #expect(env.transport.requests.count == 3)
        #expect(env.transport.requests.allSatisfy { $0.headers["Idempotency-Key"] == "2000000123" })
        #expect(Set(env.transport.requests.map(\.body)).count == 1)
        #expect(env.sleeps.sleeps.count == 2)
        #expect(env.sleeps.sleeps[0] >= 500_000_000 && env.sleeps.sleeps[0] <= 600_000_000)
        #expect(env.sleeps.sleeps[1] >= 1_000_000_000 && env.sleeps.sleeps[1] <= 1_200_000_000)
        #expect(env.store.finishedIDs == ["2000000123"])
    }

    @Test("Deneme sayısı sınırlıdır: üçüncü ağ hatasından sonra network_error döner ve işlem bitirilmez")
    func givesUpAfterMaxAttempts() async throws {
        let env = try makeEnvironment(appUserID: "user_42") { _ in throw URLError(.notConnectedToInternet) }
        let error = await caughtError { _ = try await env.monaryo.purchase(package: annualPackage()) }

        #expect(error?.code == "network_error")
        #expect(env.transport.requests.count == APIClient.maxAttempts)
        #expect(env.sleeps.sleeps.count == APIClient.maxAttempts - 1)
        #expect(env.store.finishedIDs.isEmpty)
    }

    @Test("Geçici olmayan ağ hatası ve öteki uçlar yeniden denenmez")
    func doesNotRetryPermanentErrors() async throws {
        let env = try makeEnvironment(appUserID: "user_42") { _ in throw URLError(.serverCertificateUntrusted) }
        _ = await caughtError { _ = try await env.monaryo.purchase(package: annualPackage()) }
        #expect(env.transport.requests.count == 1)
        #expect(env.sleeps.sleeps.isEmpty)

        let offline = try makeEnvironment(appUserID: "user_42") { _ in throw URLError(.timedOut) }
        _ = await caughtError { _ = try await offline.monaryo.customerInfo() }
        #expect(offline.transport.requests.count == 1)
        #expect(APIClient.NetworkRetryPolicy.transientOnly.allowsRetry(after: URLError(.dnsLookupFailed)))
        #expect(!APIClient.NetworkRetryPolicy.transientOnly.allowsRetry(after: URLError(.userAuthenticationRequired)))
        #expect(!APIClient.NetworkRetryPolicy.never.allowsRetry(after: URLError(.timedOut)))
    }

    @Test("Açılışta bitirilmemiş işlemler bildirilir ve 200'den sonra bitirilir")
    func reportsUnfinishedAtLaunch() async throws {
        let env = try makeEnvironment(
            appUserID: "user_42",
            observeUpdates: true,
            unfinished: [(id: "u1", productID: annualProductID), (id: "u2", productID: "com.acme.coins.100")],
            handler: subscriberResponse
        )
        let store = env.store
        await waitUntil { store.finishedIDs.count == 2 }

        #expect(env.log.events == [
            "http POST /sdk/v1/purchases", "finish u1",
            "http POST /sdk/v1/purchases", "finish u2",
        ])
        #expect(env.transport.requests.map { $0.headers["Idempotency-Key"] } == ["u1", "u2"])
        #expect(env.transport.requests.map { jsonObject($0.body)["signedTransaction"] as? String } == ["jws-u1", "jws-u2"])
        #expect(env.queuedEvents.isEmpty, "Bekleyen satın alma kaydı yoksa deneme olayı üretilmez")
    }

    @Test("Monaryo kabul etmezse bitirilmemiş işlem bitirilmez; sonraki açılışta yeniden denenir")
    func unfinishedStaysOnFailure() async throws {
        let env = try makeEnvironment(
            appUserID: "user_42",
            observeUpdates: true,
            unfinished: [(id: "u1", productID: annualProductID)]
        ) { _ in .json(422, Fixtures.errorBody(status: 422, code: "store_verification_failed")) }
        let transport = env.transport
        await waitUntil { transport.requests.count == 1 }
        try await Task.sleep(nanoseconds: 30_000_000)
        #expect(env.store.finishedIDs.isEmpty)
    }

    @Test("Gözlemci kipinde bitirilmemiş işlem bildirilir ama bitirilmez")
    func observerModeDoesNotFinishUnfinished() async throws {
        let env = try makeEnvironment(
            appUserID: "user_42",
            observeUpdates: true,
            observerMode: true,
            unfinished: [(id: "u1", productID: annualProductID)],
            handler: subscriberResponse
        )
        let transport = env.transport
        await waitUntil { transport.requests.count == 1 }
        try await Task.sleep(nanoseconds: 30_000_000)
        #expect(env.transport.requests.first?.headers["Idempotency-Key"] == "u1")
        #expect(env.store.finishedIDs.isEmpty)
    }

    @Test("Taranan işlem Transaction.updates ile yeniden gelirse ikinci kez bildirilmez; yenisi bildirilir")
    func scannedTransactionIsNotReportedTwice() async throws {
        let env = try makeEnvironment(
            appUserID: "user_42",
            observeUpdates: true,
            unfinished: [(id: "u1", productID: annualProductID)],
            handler: subscriberResponse
        )
        env.store.emitUpdate(id: "u1", productID: annualProductID)
        env.store.emitUpdate(id: "u2", productID: annualProductID)
        let store = env.store
        await waitUntil { store.finishedIDs.contains("u2") }

        #expect(env.transport.requests.map { $0.headers["Idempotency-Key"] } == ["u1", "u2"])
    }

    @Test("Test Store'da mağaza dinlenmez ve taranmaz")
    func testStoreSkipsStore() async throws {
        let env = try makeEnvironment(
            appUserID: "user_42",
            useTestStore: true,
            unfinished: [(id: "u1", productID: annualProductID)],
            handler: subscriberResponse
        )
        try await Task.sleep(nanoseconds: 30_000_000)
        #expect(env.transport.requests.isEmpty)
    }
}

// MARK: - Günlük düzeyi

@Suite("Günlük düzeyi", .serialized)
struct LogLevelTests {
    private struct Entry: Sendable {
        let level: Monaryo.LogLevel
        let category: String
        let message: String
    }

    /// Düzeyi ve yakalayıcıyı kurar, gövdeyi çalıştırır, sonra eski ayarları geri yükler.
    private func capturing(level: Monaryo.LogLevel, _ body: () async throws -> Void) async rethrows -> [Entry] {
        let entries = Box<[Entry]>([])
        let previous = Monaryo.logLevel
        Monaryo.logLevel = level
        LogSettings.shared.sink = { level, category, message in
            entries.update { $0.append(Entry(level: level, category: category, message: message)) }
        }
        defer {
            LogSettings.shared.sink = nil
            Monaryo.logLevel = previous
        }
        try await body()
        return entries.value
    }

    @Test("Varsayılan düzey warn; düzeyler önem sırasına göre karşılaştırılır")
    func defaults() {
        #expect(LogSettings().level == .warn)
        #expect(Monaryo.LogLevel.allCases == [.none, .error, .warn, .info, .debug])
        #expect(Monaryo.LogLevel.error < .warn && Monaryo.LogLevel.warn < .info && Monaryo.LogLevel.info < .debug)

        let previous = Monaryo.logLevel
        Monaryo.logLevel = .debug
        #expect(Monaryo.logLevel == .debug)
        Monaryo.logLevel = previous
    }

    @Test("Yalnız seçilen düzey ve daha önemlileri yazılır; none hepsini kapatır")
    func filtersByLevel() async {
        let marker = "düzey-sınaması-\(UUID().uuidString)"
        let logger = MonaryoLogger(category: "Test")
        func emit() {
            logger.error("\(marker) error")
            logger.warn("\(marker) warn")
            logger.info("\(marker) info")
            logger.debug("\(marker) debug")
        }
        func levels(_ level: Monaryo.LogLevel) async -> [Monaryo.LogLevel] {
            await capturing(level: level) { emit() }.filter { $0.message.hasPrefix(marker) }.map(\.level)
        }

        #expect(await levels(.none) == [])
        #expect(await levels(.error) == [.error])
        #expect(await levels(.warn) == [.error, .warn])
        #expect(await levels(.info) == [.error, .warn, .info])
        #expect(await levels(.debug) == [.error, .warn, .info, .debug])
    }

    @Test("Kapalı düzeyin iletisi hiç üretilmez")
    func messageIsLazy() async {
        let built = Box(0)
        func message() -> String {
            built.update { $0 += 1 }
            return "tembel ileti"
        }
        _ = await capturing(level: .error) { MonaryoLogger(category: "Test").debug(message()) }
        #expect(built.value == 0)
    }

    @Test("SDK'nın günlükleri düzeye bağlıdır ve anahtar, JWS, kullanıcı kimliği, e-posta içermez")
    func sdkLogsCarryNoSecrets() async throws {
        let userID = "ali@example.com"
        let entries = try await capturing(level: .debug) {
            let online = Box(true)
            let env = try makeEnvironment(appUserID: userID, observeUpdates: true) { request in
                if !online.value { throw URLError(.timedOut) }
                if request.url.path == "/sdk/v1/events" {
                    return .json(422, #"{ "status": 422, "code": "validation_failed", "detail": "ali@example.com geçersiz" }"#)
                }
                return .json(200, Fixtures.subscriber(appUserID: userID, premiumActive: true))
            }
            // İmzasız yanıt (uyarı), başarılı satın alma, reddedilen olaylar (hata).
            _ = try await env.monaryo.customerInfo()
            _ = try await env.monaryo.purchase(package: annualPackage())
            await env.monaryo.flushPaywallEvents()
            // Çevrimdışı: önbelleğe dönüş (bilgi), yeniden deneme (ayrıntı), bildirilemeyen işlemler (hata).
            online.value = false
            env.clock.advance(by: 600)
            _ = try await env.monaryo.customerInfo()
            _ = await caughtError { _ = try await env.monaryo.purchase(package: annualPackage()) }
            env.store.setEntitlements([(id: "t1", productID: annualProductID)])
            _ = await caughtError { _ = try await env.monaryo.restorePurchases() }
            env.store.emitUpdate(id: "u1", productID: annualProductID)
            let transport = env.transport
            let expected = transport.requests.count + APIClient.maxAttempts
            await waitUntil { transport.requests.count >= expected }
            try await Task.sleep(nanoseconds: 30_000_000)
            env.store.setOutcome(.failure(StoreKitError.networkError(URLError(.timedOut, userInfo: [
                NSURLErrorFailingURLStringErrorKey: "https://buy.itunes.apple.com/?account=ali@example.com",
            ]))))
            _ = await caughtError { _ = try await env.monaryo.purchase(package: annualPackage()) }
        }

        let messages = entries.map(\.message)
        #expect(messages.contains { $0.contains("Yanıt imzası doğrulanamadı (GET /sdk/v1/subscribers/{id}, 200)") })
        #expect(messages.contains { $0.contains("Olaylar kalıcı hatayla reddedildi (validation_failed [status 422])") })
        #expect(messages.contains { $0.contains("önbellekteki değer kullanılıyor") })
        #expect(messages.contains { $0.contains("POST /sdk/v1/purchases yeniden deneniyor") })
        #expect(messages.contains { $0.contains("Geri yüklenen işlem bildirilemedi: network_error") })
        #expect(messages.contains { $0.contains("Mağazadan gelen işlem bildirilemedi: network_error") })
        #expect(messages.contains { $0.contains("purchase_failed: store_error [reason network_error, storeCode StoreKitError.networkError]") })
        for secret in [userID, "ali%40example.com", "mpk_test_123", "jws-", "itunes"] {
            #expect(!messages.contains { $0.contains(secret) }, "Günlükte gizli veri: \(secret)")
        }
    }

    @Test("Hata özeti yalnız kod, durum ve izleme kimliği taşır; yoldaki kimlik gizlenir")
    func describeAndRedaction() {
        #expect(MonaryoLogger.describe(MonaryoError.invalidAppUserID("ali@example.com")) == "invalid_app_user_id")
        let server = MonaryoError.server(.init(status: 422, code: "validation_failed", detail: "ali@example.com", traceId: "6a94"))
        #expect(MonaryoLogger.describe(server) == "validation_failed [status 422, trace_id 6a94]")
        #expect(MonaryoLogger.describe(CancellationError()) == "cancelled")
        #expect(MonaryoLogger.describe(URLError(.timedOut)) == "NSURLErrorDomain(-1001)")
        #expect(MonaryoLogger.redactedPath("/sdk/v1/subscribers/ali%40example.com/wallet/spend") == "/sdk/v1/subscribers/{id}/wallet/spend")
        #expect(MonaryoLogger.redactedPath("/sdk/v1/purchases") == "/sdk/v1/purchases")
    }
}
