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

/// Hata fırlatması beklenen çağrının hatasını döndürür.
private func caughtError(_ body: () async throws -> Void) async -> MonaryoError? {
    do {
        try await body()
        return nil
    } catch {
        return error as? MonaryoError
    }
}

// MARK: - Hata nedenleri

@Suite("Satın alma hata nedenleri (sözleşme 7.5)")
struct PurchaseFailureReasonTests {
    @Test("StoreKit hataları sözleşmedeki nedene ve ham koda eşlenir")
    func mapsStoreKitErrors() {
        var cases: [(any Error, String, String)] = [
            (StoreKitError.networkError(URLError(.notConnectedToInternet)), "StoreKitError.networkError", "network_error"),
            (StoreKitError.systemError(NSError(domain: "ASDErrorDomain", code: 500)), "StoreKitError.systemError", "store_problem"),
            (StoreKitError.unknown, "StoreKitError.unknown", "store_problem"),
            (StoreKitError.notAvailableInStorefront, "StoreKitError.notAvailableInStorefront", "product_not_available"),
            (StoreKitError.notEntitled, "StoreKitError.notEntitled", "not_entitled"),
            (Product.PurchaseError.invalidQuantity, "PurchaseError.invalidQuantity", "developer_error"),
            (Product.PurchaseError.productUnavailable, "PurchaseError.productUnavailable", "product_not_available"),
            (Product.PurchaseError.purchaseNotAllowed, "PurchaseError.purchaseNotAllowed", "billing_unavailable"),
            (Product.PurchaseError.ineligibleForOffer, "PurchaseError.ineligibleForOffer", "offer_not_eligible"),
            (Product.PurchaseError.invalidOfferIdentifier, "PurchaseError.invalidOfferIdentifier", "offer_invalid"),
            (Product.PurchaseError.invalidOfferPrice, "PurchaseError.invalidOfferPrice", "offer_invalid"),
            (Product.PurchaseError.invalidOfferSignature, "PurchaseError.invalidOfferSignature", "offer_invalid"),
            (Product.PurchaseError.missingOfferParameters, "PurchaseError.missingOfferParameters", "offer_invalid"),
        ]
        if #available(iOS 18.4, macOS 15.4, *) {
            cases.append((StoreKitError.unsupported, "StoreKitError.unsupported", "feature_not_supported"))
        }
        for (source, storeCode, reason) in cases {
            let error = StoreFailure.monaryoError(for: source)
            #expect(error.code == "store_error", "code değişmez: \(storeCode)")
            #expect(error.storeCode == storeCode)
            #expect(error.failureReason == reason, "\(storeCode)")
            if case .store = error {} else { Issue.record("store case'i bekleniyordu: \(storeCode)") }
        }
    }

    @Test("Vazgeçme ayrı sonuçtur; SDK hataları değişmeden geçer; bilinmeyen hata store_problem olur")
    func specialCases() {
        #expect(StoreFailure.monaryoError(for: StoreKitError.userCancelled) == .purchaseCancelled)
        #expect(StoreFailure.monaryoError(for: MonaryoError.paymentPending) == .paymentPending)

        let unknown = StoreFailure.monaryoError(for: NSError(domain: "SKErrorDomain", code: 2))
        #expect(unknown.code == "store_error")
        #expect(unknown.storeCode == "SKErrorDomain(2)")
        #expect(unknown.failureReason == "store_problem")
    }

    @Test("Mağaza dışı hatalarda neden yoktur; vazgeçme, bekleme ve bulunamayan ürün nedeni taşır")
    func reasonsOfOtherErrors() {
        #expect(MonaryoError.purchaseCancelled.failureReason == MonaryoError.FailureReason.cancelled)
        #expect(MonaryoError.paymentPending.failureReason == MonaryoError.FailureReason.pending)
        #expect(MonaryoError.productNotAvailable(productID: "p").failureReason == "product_not_available")
        #expect(MonaryoError.client(.init(code: .offerNotEligible, message: "")).failureReason == "offer_not_eligible")
        #expect(MonaryoError.network(URLError(.timedOut)).failureReason == nil)
        #expect(MonaryoError.server(.init(status: 422, code: "store_verification_failed")).failureReason == nil)
        #expect(MonaryoError.purchaseCancelled.storeCode == nil)

        // 1.3.0 ve öncesinin biçimsiz açıklaması: kod aynı, neden genel, ham kod yok.
        let legacy = MonaryoError.store(description: "Bilinmeyen StoreKit satın alma sonucu")
        #expect(legacy.code == "store_error")
        #expect(legacy.failureReason == "store_problem")
        #expect(legacy.storeCode == nil)
        #expect(MonaryoError.store(description: "[boşluk var] x").storeCode == nil)
    }

    @Test("Ham kod ve açıklama kişisel veri ya da hata iletisi taşımaz; ham kod en çok 80 ASCII karakterdir")
    func noPersonalData() {
        let underlying = URLError(.notConnectedToInternet, userInfo: [
            NSURLErrorFailingURLStringErrorKey: "https://buy.itunes.apple.com/?account=ali@example.com",
            NSLocalizedDescriptionKey: "ali@example.com hesabına ulaşılamadı",
        ])
        let error = StoreFailure.monaryoError(for: StoreKitError.networkError(underlying))
        #expect(error.storeCode == "StoreKitError.networkError")
        #expect(error.errorDescription?.contains("ali@example.com") == false)
        #expect(error.errorDescription?.contains("itunes") == false)

        let system = StoreFailure.monaryoError(for: StoreKitError.systemError(NSError(
            domain: "ASDErrorDomain", code: 500, userInfo: [NSLocalizedDescriptionKey: "ali@example.com"]
        )))
        #expect(system.errorDescription?.contains("ali@example.com") == false)
        #expect(system.errorDescription?.contains("ASDErrorDomain(500)") == true)

        let long = StoreFailure.monaryoError(for: NSError(domain: String(repeating: "ş alan ", count: 40), code: 7))
        let code = long.storeCode ?? ""
        #expect(code.count == 80)
        #expect(code.unicodeScalars.allSatisfy { (0x21...0x7E).contains($0.value) })
    }

    @Test("Mağaza hatası uygulamaya store_error koduyla, neden ve ham kodla ulaşır")
    func purchaseSurfacesReason() async throws {
        let env = try makeEnvironment(appUserID: "user_42", handler: subscriberResponse)
        env.store.setOutcome(.failure(Product.PurchaseError.productUnavailable))

        let error = try #require(await caughtError { _ = try await env.monaryo.purchase(package: annualPackage()) })
        #expect(error.code == "store_error")
        #expect(error.failureReason == "product_not_available")
        #expect(error.storeCode == "PurchaseError.productUnavailable")
        #expect((error as NSError).localizedFailureReason == "product_not_available")
        #expect(env.transport.requests.isEmpty)
    }
}

// MARK: - Deneme olayları

@Suite("Satın alma denemesi olayları (sözleşme 3.6.1)")
struct PurchaseAttemptEventTests {
    private static let context = DeviceContext(countryCode: "TR", appVersion: "1.4.0", preferredLanguage: "tr-TR")

    private func isUUIDv4(_ value: String) -> Bool {
        guard let uuid = UUID(uuidString: value), uuid.uuidString.lowercased() == value else { return false }
        let characters = Array(value)
        return characters[14] == "4" && "89ab".contains(characters[19])
    }

    @Test("Başarılı satın alma purchase_completed olayını paket, paywall, yerleşim ve deney bilgisiyle kuyruğa yazar")
    func completedWithPaywallContext() async throws {
        let offeringsJSON = PaywallFixtures.offeringsJSON()
            .replacingOccurrences(of: #""version": 3"#, with: #""version": 3, "placement": "onboarding""#)
        let env = try makeEnvironment(appUserID: "user_42", products: PaywallFixtures.products, deviceContext: Self.context) { request in
            request.url.path == "/sdk/v1/offerings" ? .json(200, offeringsJSON) : subscriberResponse(request)
        }
        let package = try #require(try await env.monaryo.offerings(placement: "onboarding").current?.annual)

        _ = try await env.monaryo.purchase(package: package)

        let event = try #require(env.queuedEvents.first)
        #expect(env.queuedEvents.count == 1)
        #expect(event.type == "purchase_completed")
        #expect(isUUIDv4(event.id))
        #expect(event.appUserId == "user_42")
        #expect(event.occurredAt == MonaryoCoding.formatDate(env.clock.now))
        #expect(event.store == "apple")
        #expect(event.productId == annualProductID)
        #expect(event.offeringId == "default")
        #expect(event.packageId == "$annual")
        #expect(event.paywallId == "default")
        #expect(event.paywallVersion == 3)
        #expect(event.placement == "onboarding")
        #expect(event.experimentId == "5f0c")
        #expect(event.variant == "b")
        #expect(event.locale == "tr-TR")
        #expect(event.errorCode == nil)
        #expect(event.storeCode == nil)
    }

    @Test("Paywall'suz pakette yalnız teklif ve paket kimliği gönderilir")
    func completedWithoutPaywall() async throws {
        let env = try makeEnvironment(appUserID: "user_42", handler: subscriberResponse)
        _ = try await env.monaryo.purchase(package: annualPackage())

        let event = try #require(env.queuedEvents.first)
        #expect(event.type == "purchase_completed")
        #expect(event.offeringId == "default")
        #expect(event.packageId == "$annual")
        #expect(event.paywallId == nil)
        #expect(event.placement == nil)
        #expect(event.experimentId == nil)
    }

    @Test("Vazgeçme purchase_cancelled, onay bekleme purchase_pending olayı üretir; hata kodu gönderilmez")
    func cancelledAndPending() async throws {
        let env = try makeEnvironment(appUserID: "user_42", handler: subscriberResponse)

        env.store.setOutcome(.cancelled)
        #expect(await caughtError { _ = try await env.monaryo.purchase(package: annualPackage()) } == .purchaseCancelled)
        env.store.setOutcome(.pending)
        #expect(await caughtError { _ = try await env.monaryo.purchase(package: annualPackage()) } == .paymentPending)

        #expect(env.queuedEvents.map(\.type) == ["purchase_cancelled", "purchase_pending"])
        #expect(env.queuedEvents.allSatisfy { $0.errorCode == nil && $0.storeCode == nil && $0.productId == annualProductID })
        #expect(env.transport.requests.isEmpty)
    }

    @Test("Mağaza hatasında errorCode 7.5 nedeni, storeCode mağazanın ham kodudur")
    func failedByStore() async throws {
        let env = try makeEnvironment(appUserID: "user_42", handler: subscriberResponse)
        env.store.setOutcome(.failure(StoreKitError.networkError(URLError(.timedOut))))

        let error = try #require(await caughtError { _ = try await env.monaryo.purchase(package: annualPackage()) })
        #expect(error.code == "store_error")

        let event = try #require(env.queuedEvents.first)
        #expect(event.type == "purchase_failed")
        #expect(event.errorCode == "network_error")
        #expect(event.storeCode == "StoreKitError.networkError")
        #expect(event.store == "apple")
    }

    @Test("Monaryo reddederse errorCode sunucu kodu, Monaryo'ya ulaşılamazsa network_error olur")
    func failedByMonaryo() async throws {
        let rejected = try makeEnvironment(appUserID: "user_42") { _ in
            .json(422, Fixtures.errorBody(status: 422, code: "store_verification_failed"))
        }
        _ = await caughtError { _ = try await rejected.monaryo.purchase(package: annualPackage()) }
        #expect(rejected.queuedEvents.map(\.type) == ["purchase_failed"])
        #expect(rejected.queuedEvents.first?.errorCode == "store_verification_failed")
        #expect(rejected.queuedEvents.first?.storeCode == nil)

        let offline = try makeEnvironment(appUserID: "user_42") { _ in throw URLError(.notConnectedToInternet) }
        _ = await caughtError { _ = try await offline.monaryo.purchase(package: annualPackage()) }
        #expect(offline.queuedEvents.map(\.errorCode) == ["network_error"])
    }

    @Test("errorCode sözleşmedeki biçime uymuyorsa unknown_error gönderilir")
    func errorCodeFormat() {
        #expect(PurchaseAttemptErrorCode.make(for: MonaryoError.server(.init(status: 400, code: "Bad Code!"))) == "unknown_error")
        #expect(PurchaseAttemptErrorCode.make(for: MonaryoError.server(.init(status: 409, code: "store_not_configured"))) == "store_not_configured")
        #expect(PurchaseAttemptErrorCode.make(for: URLError(.timedOut)) == "unknown_error")
        #expect(PurchaseAttemptErrorCode.isValid("a1"))
        #expect(!PurchaseAttemptErrorCode.isValid("a"))
        #expect(!PurchaseAttemptErrorCode.isValid(String(repeating: "a", count: 49)))
    }

    @Test("Teklifli satın alma ve plan değişimi de olay üretir")
    func offerAndChangeSubscription() async throws {
        let env = try makeEnvironment(appUserID: "user_42", handler: subscriberResponse)
        let winBack = StoreOffer(store: .apple, kind: .winBack, productID: annualProductID, offerIdentifier: "winback_1")
        _ = try await env.monaryo.purchase(package: annualPackage(), offer: winBack)
        _ = try await env.monaryo.changeSubscription(to: annualPackage())

        let google = StoreOffer(store: .google, kind: .developerOffer, productID: annualProductID, offerIdentifier: "x")
        let error = await caughtError { _ = try await env.monaryo.purchase(package: annualPackage(), offer: google) }
        #expect(error?.code == "offer_not_supported")

        #expect(env.queuedEvents.map(\.type) == ["purchase_completed", "purchase_completed", "purchase_failed"])
        #expect(env.queuedEvents.last?.errorCode == "offer_not_supported")
    }

    @Test("Test Store'da store alanı test olur")
    func testStore() async throws {
        let env = try makeEnvironment(appUserID: "user_42", useTestStore: true, handler: subscriberResponse)
        let package = Package(
            identifier: "$annual",
            offeringIdentifier: "default",
            storeProduct: .testStore(productIdentifier: annualProductID, packageIdentifier: "$annual")
        )
        _ = try await env.monaryo.purchase(package: package)
        _ = try await env.monaryo.restorePurchases()

        #expect(env.queuedEvents.map(\.type) == ["purchase_completed", "restore_completed"])
        #expect(env.queuedEvents.allSatisfy { $0.store == "test" })
    }

    @Test("Geri yükleme restore_completed (işlem olmasa da) ya da restore_failed gönderir; productId yoktur")
    func restoreEvents() async throws {
        let env = try makeEnvironment(appUserID: "user_42") { request in
            request.headers["Idempotency-Key"] == "bad"
                ? .json(422, Fixtures.errorBody(status: 422, code: "product_not_configured"))
                : .json(200, Fixtures.subscriber(appUserID: "user_42"))
        }
        _ = try await env.monaryo.restorePurchases()
        env.store.setEntitlements([(id: "good", productID: "x")])
        _ = try await env.monaryo.restorePurchases()
        env.store.setEntitlements([(id: "bad", productID: "y")])
        _ = await caughtError { _ = try await env.monaryo.restorePurchases() }

        let events = env.queuedEvents
        #expect(events.map(\.type) == ["restore_completed", "restore_completed", "restore_failed"])
        #expect(events.map(\.errorCode) == [nil, nil, "product_not_configured"])
        #expect(events.allSatisfy { $0.productId == nil && $0.store == "apple" && $0.offeringId == nil })
    }

    @Test("Hazır paywall'daki geri yükleme olayı paywall bilgisini taşır")
    func restoreFromPaywall() async throws {
        let env = try makeEnvironment(appUserID: "user_42") { _ in .json(200, Fixtures.subscriber(appUserID: "user_42")) }
        _ = try await PaywallActions.live(env.monaryo).restore(try PaywallFixtures.offering())

        let event = try #require(env.queuedEvents.first)
        #expect(event.type == "restore_completed")
        #expect(event.offeringId == "default")
        #expect(event.paywallId == "default")
        #expect(event.paywallVersion == 3)
        #expect(event.packageId == nil)
    }

    @Test("Gözlemci kipinde deneme olayı gönderilmez")
    func observerMode() async throws {
        let env = try makeEnvironment(appUserID: "user_42", observeUpdates: true, observerMode: true, handler: subscriberResponse)
        env.store.setEntitlements([(id: "1", productID: annualProductID)])
        _ = try await env.monaryo.syncPurchases()
        _ = try await env.monaryo.restorePurchases()
        _ = await caughtError { _ = try await env.monaryo.purchase(package: annualPackage()) }
        env.store.emitUpdate(id: "2", productID: annualProductID)
        let transport = env.transport
        await waitUntil { transport.requests.count == 3 }

        #expect(env.queuedEvents.isEmpty)
        #expect(env.transport.requests.allSatisfy { $0.url.path == "/sdk/v1/purchases" })
    }

    @Test("Bekleyen ödeme Transaction.updates ile tamamlanınca purchase_completed aynı bağlamla gönderilir")
    func pendingCompletesLater() async throws {
        let store = InMemoryKeyValueStore()
        let env = try makeEnvironment(appUserID: "user_42", keyValueStore: store, observeUpdates: true, handler: subscriberResponse)
        env.store.setOutcome(.pending)
        _ = await caughtError { _ = try await env.monaryo.purchase(package: annualPackage()) }
        #expect(PendingPurchaseStore(store: store).load().map(\.productId) == [annualProductID])

        // Başka ürünün yenilemesi deneme sayılmaz.
        env.store.emitUpdate(id: "renewal-1", productID: "com.acme.other")
        env.store.emitUpdate(id: "approved-1", productID: annualProductID)
        let fake = env.store
        await waitUntil { fake.finishedIDs.count == 2 && PaywallEventQueue(store: store).load().count == 2 }

        let events = env.queuedEvents
        #expect(events.map(\.type) == ["purchase_pending", "purchase_completed"])
        #expect(events.last?.productId == annualProductID)
        #expect(events.last?.offeringId == "default")
        #expect(events.last?.packageId == "$annual")
        #expect(PendingPurchaseStore(store: store).load().isEmpty)

        // Kayıt silindi: aynı ürünün sonraki yenilemesi yeni olay üretmez.
        env.store.emitUpdate(id: "renewal-2", productID: annualProductID)
        await waitUntil { fake.finishedIDs.count == 3 }
        #expect(env.queuedEvents.count == 2)
    }

    @Test("Bekleyen kayıt başarılı satın almada silinir, süresi geçince kullanılmaz")
    func pendingStoreRules() {
        let store = PendingPurchaseStore(store: InMemoryKeyValueStore())
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let context = PurchaseAttemptContext(offeringId: "default", packageId: "$annual")

        store.save(productID: "p", context: context, at: start)
        #expect(store.take(productID: "p", at: start.addingTimeInterval(60)) == context)
        #expect(store.take(productID: "p", at: start) == nil)

        store.save(productID: "p", context: context, at: start)
        #expect(store.take(productID: "p", at: start.addingTimeInterval(PendingPurchaseStore.maxAge + 1)) == nil)
        #expect(store.load().isEmpty)

        for index in 0..<(PendingPurchaseStore.maxCount + 5) {
            store.save(productID: "p\(index)", context: .none, at: start)
        }
        #expect(store.load().count == PendingPurchaseStore.maxCount)
        #expect(store.load().first?.productId == "p5")
    }

    @Test("Olay sözleşmedeki alanlarla gönderilir; gönderim hatası satın alma sonucunu etkilemez ve olay kuyrukta kalır")
    func sendsEventAndIgnoresFailure() async throws {
        let failEvents = Counter()
        let env = try makeEnvironment(appUserID: "user_42", flushesAttemptEvents: true) { request in
            guard request.url.path == "/sdk/v1/events" else { return subscriberResponse(request) }
            return failEvents.increment() == 1
                ? .json(503, Fixtures.errorBody(status: 503, code: "store_unavailable"))
                : .json(200, #"{ "accepted": 1, "duplicates": 0 }"#)
        }
        env.store.setOutcome(.failure(Product.PurchaseError.purchaseNotAllowed))
        let error = await caughtError { _ = try await env.monaryo.purchase(package: annualPackage()) }
        #expect(error?.failureReason == "billing_unavailable")

        let transport = env.transport
        let store = env.keyValueStore
        await waitUntil {
            transport.requests.contains { $0.url.path == "/sdk/v1/events" } && PaywallEventQueue(store: store).load().isEmpty
        }
        let request = try #require(env.transport.requests.last { $0.url.path == "/sdk/v1/events" })
        let sent = try #require((jsonObject(request.body)["events"] as? [[String: Any]])?.first)
        #expect(sent["type"] as? String == "purchase_failed")
        #expect(sent["store"] as? String == "apple")
        #expect(sent["productId"] as? String == annualProductID)
        #expect(sent["errorCode"] as? String == "billing_unavailable")
        #expect(sent["storeCode"] as? String == "PurchaseError.purchaseNotAllowed")
        #expect(sent["offeringId"] as? String == "default")
        #expect(sent["packageId"] as? String == "$annual")
        #expect(Set(sent.keys) == ["id", "type", "appUserId", "occurredAt", "store", "productId", "errorCode", "storeCode", "offeringId", "packageId"])
    }

    @Test("Olay ucu sürekli hata verse de satın alma başarıyla döner; olay sonra gönderilmek üzere saklanır")
    func eventFailureKeepsPurchaseResult() async throws {
        let env = try makeEnvironment(appUserID: "user_42", flushesAttemptEvents: true) { request in
            if request.url.path == "/sdk/v1/events" { throw URLError(.notConnectedToInternet) }
            return subscriberResponse(request)
        }
        let result = try await env.monaryo.purchase(package: annualPackage())
        #expect(result.customerInfo.isEntitlementActive("premium"))
        #expect(env.store.finishedIDs == ["1000"])

        let transport = env.transport
        await waitUntil { transport.requests.contains { $0.url.path == "/sdk/v1/events" } }
        #expect(env.queuedEvents.map(\.type) == ["purchase_completed"])
    }
}

// MARK: - appAccountToken

@Suite("Satın almanın aboneye bağlanması (sözleşme 7.6)")
struct AppAccountTokenTests {
    @Test("Bilinen test vektörü: sunucu aynı kuralı uygular")
    func knownVector() {
        #expect(AppAccountToken.derive(appUserID: "user_42").uuidString.lowercased() == "573baabb-5ca4-5a23-b3a1-18d027eadd8d")
        #expect(Monaryo.appAccountToken(forAppUserID: "user_42").uuidString.lowercased() == "573baabb-5ca4-5a23-b3a1-18d027eadd8d")
        // UTF-8 baytları özetlenir.
        #expect(AppAccountToken.derive(appUserID: "kullanıcı@örnek.com").uuidString.lowercased() == "f1632657-5745-5ec1-96e5-2200dc9e5a56")
    }

    @Test("Her kimlikte sürüm 5 ve RFC 4122 varyantı; aynı kimlik aynı değeri verir")
    func versionAndVariant() {
        for id in ["a", "user_42", "$anon:3f1c2b3a-1111-4222-8333-944455556666", String(repeating: "x", count: 128)] {
            let text = Array(AppAccountToken.derive(appUserID: id).uuidString.lowercased())
            #expect(text[14] == "5")
            #expect("89ab".contains(text[19]))
            #expect(AppAccountToken.derive(appUserID: id) == AppAccountToken.derive(appUserID: id))
        }
        #expect(AppAccountToken.derive(appUserID: "user_42") != AppAccountToken.derive(appUserID: "user_43"))
    }

    @Test("Bütün StoreKit satın almaları kullanıcıdan türetilen jetonla yapılır; kimlik değişince jeton da değişir")
    func everyPurchaseCarriesToken() async throws {
        let env = try makeEnvironment(appUserID: "user_42") { request in
            if request.url.path.hasSuffix("/identify") {
                return .json(200, Fixtures.subscriber(appUserID: "user_43", extra: #", "created": true"#))
            }
            return subscriberResponse(request)
        }
        _ = try await env.monaryo.purchase(package: annualPackage())
        let winBack = StoreOffer(store: .apple, kind: .winBack, productID: annualProductID, offerIdentifier: "winback_1")
        _ = try await env.monaryo.purchase(package: annualPackage(), offer: winBack)
        _ = try await env.monaryo.changeSubscription(to: annualPackage())
        _ = try await env.monaryo.logIn("user_43")
        _ = try await env.monaryo.purchase(package: annualPackage())

        let tokens = env.store.receivedOptions.map { $0.appAccountToken?.uuidString.lowercased() }
        let first = "573baabb-5ca4-5a23-b3a1-18d027eadd8d"
        #expect(tokens == [first, first, first, AppAccountToken.derive(appUserID: "user_43").uuidString.lowercased()])
    }

    @Test("Promosyon teklifinde imza isteği ve satın alma aynı türetilmiş jetonu kullanır")
    func promotionalOfferUsesDerivedToken() async throws {
        let env = try makeEnvironment(appUserID: "user_42") { request in
            request.url.path == "/sdk/v1/offers/sign"
                ? .json(200, OfferFixtures.signatureJSON(jws: "eyJhbGciOiJFUzI1NiJ9.e30.c2ln"))
                : subscriberResponse(request)
        }
        _ = try await env.monaryo.purchase(package: annualPackage(), offer: OfferFixtures.promotional)

        let signBody = jsonObject(env.transport.requests.first?.body)
        #expect(signBody["appAccountToken"] as? String == "573baabb-5ca4-5a23-b3a1-18d027eadd8d")
        #expect(env.store.receivedOptions.first?.appAccountToken == AppAccountToken.derive(appUserID: "user_42"))
    }
}
