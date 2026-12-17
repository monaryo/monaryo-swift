import Foundation
import Testing
@testable import MonaryoSwift

enum OfferFixtures {
    /// Sözleşme 3.8.1 örnek yanıtı.
    static let offersJSON = #"""
    {
      "offers": [
        { "store": "apple", "kind": "promotional", "productId": "com.acme.premium.annual", "offerIdentifier": "comeback50",
          "displayName": "Geri dön %50", "eligible": true, "requiresSignature": true },
        { "store": "google", "kind": "offer_code", "productId": "premium_annual", "offerIdentifier": "basin",
          "displayName": "Basın", "eligible": true, "requiresSignature": false,
          "code": "BASIN2026", "redemptionUrl": "https://play.google.com/redeem?code=BASIN2026" },
        { "store": "apple", "kind": "loyalty_bonus", "productId": "com.acme.premium.annual", "offerIdentifier": "x",
          "displayName": "Yeni tür", "eligible": false, "requiresSignature": false }
      ]
    }
    """#

    /// Sözleşme 3.8.2 örnek yanıtı.
    static func signatureJSON(jws: String?) -> String {
        let jwsField = jws.map { #", "jws": "\#($0)""# } ?? ""
        return #"""
        { "keyIdentifier": "2X9R4HXF34", "productId": "com.acme.premium.annual", "offerIdentifier": "comeback50",
          "nonce": "a1b2c3d4-0000-4000-8000-1234567890ab", "timestamp": 1765983600000,
          "signature": "MEUCIQ==", "expiresAt": "2026-12-13T09:30:00Z"\#(jwsField) }
        """#
    }

    static let promotional = StoreOffer(
        store: .apple,
        kind: .promotional,
        productID: "com.acme.premium.annual",
        offerIdentifier: "comeback50",
        displayName: "Geri dön %50",
        isEligible: true,
        requiresSignature: true
    )

    static let testStoreTransaction = #"""
    , "transaction": { "store": "test", "environment": "sandbox", "productId": "com.acme.premium.annual",
      "productType": "subscription", "transactionId": "test_Q2x", "originalTransactionId": "test_Q2x", "status": "active",
      "purchasedAt": "2026-12-12T09:30:00Z", "expiresAt": "2027-12-12T09:30:00Z", "revokedAt": null, "willRenew": true }
    """#
}

@Suite("Teklifler (sözleşme 3.8)")
struct StoreOfferTests {
    private func annualPackage() -> Package {
        Package(identifier: "$annual", offeringIdentifier: "default", storeProduct: FakeStore.defaultProducts[0])
    }

    @Test("offers(productID:) doğru adresi çağırır; alanlar ve bilinmeyen tür çözülür")
    func listOffers() async throws {
        let env = try makeEnvironment(appUserID: "user_42") { _ in .json(200, OfferFixtures.offersJSON) }
        let offers = try await env.monaryo.offers(productID: "com.acme.premium.annual")

        let request = try #require(env.transport.requests.first)
        #expect(request.method == "GET")
        #expect(request.url.absoluteString
            == "https://api.test.monaryo.com/sdk/v1/offers?appUserId=user_42&productId=com.acme.premium.annual")
        #expect(offers.count == 3)
        #expect(offers[0] == OfferFixtures.promotional)
        #expect(offers[1].kind == .offerCode)
        #expect(offers[1].store == .google)
        #expect(offers[1].code == "BASIN2026")
        #expect(offers[1].redemptionURL?.absoluteString == "https://play.google.com/redeem?code=BASIN2026")
        #expect(offers[2].kind.rawValue == "loyalty_bonus")
        #expect(!offers[2].kind.isKnown)
        #expect(!offers[2].isEligible)

        // Köprüler için JSON'a geri yazılabilir.
        let encoded = jsonObject(try JSONEncoder().encode(offers[1]))
        #expect(encoded["eligible"] as? Bool == true)
        #expect(encoded["productId"] as? String == "premium_annual")
        #expect(encoded["redemptionUrl"] as? String == "https://play.google.com/redeem?code=BASIN2026")
    }

    @Test("Promosyon teklifi: önce imza istenir, satın alma aynı appAccountToken ve JWS ile yapılır")
    func promotionalPurchase() async throws {
        let env = try makeEnvironment(appUserID: "user_42") { request in
            if request.url.path == "/sdk/v1/offers/sign" { return .json(200, OfferFixtures.signatureJSON(jws: "eyJhbGciOiJFUzI1NiJ9.e30.c2ln")) }
            return .json(200, Fixtures.subscriber(appUserID: "user_42", premiumActive: true))
        }
        env.store.setOutcome(.success(id: "2000000999", productID: "com.acme.premium.annual"))

        let result = try await env.monaryo.purchase(package: annualPackage(), offer: OfferFixtures.promotional)
        #expect(result.customerInfo.isEntitlementActive("premium"))
        #expect(env.log.events == [
            "http POST /sdk/v1/offers/sign",
            "purchase com.acme.premium.annual",
            "http POST /sdk/v1/purchases",
            "finish 2000000999",
        ])

        let signRequest = try #require(env.transport.requests.first)
        let body = jsonObject(signRequest.body)
        #expect(body["appUserId"] as? String == "user_42")
        #expect(body["productId"] as? String == "com.acme.premium.annual")
        #expect(body["offerIdentifier"] as? String == "comeback50")
        let token = try #require(body["appAccountToken"] as? String)
        #expect(token == token.lowercased())

        let options = try #require(env.store.receivedOptions.first)
        #expect(options.appAccountToken?.uuidString.lowercased() == token)
        guard case .promotional(let signature)? = options.offer else {
            Issue.record("Promosyon seçeneği bekleniyordu")
            return
        }
        #expect(signature.jws == "eyJhbGciOiJFUzI1NiJ9.e30.c2ln")
        #expect(signature.keyIdentifier == "2X9R4HXF34")
        #expect(signature.timestamp == 1_765_983_600_000)

        // Teklifli satın almada ürün fiyatı gönderilmez (ödenen tutar farklıdır).
        let purchaseBody = jsonObject(env.transport.requests[1].body)
        #expect(purchaseBody["priceMicros"] == nil)
        #expect(purchaseBody["presentedOfferingId"] as? String == "default")
    }

    @Test("Win-back teklifi StoreKit'e teklif kimliğiyle iletilir; imza istenmez")
    func winBackPurchase() async throws {
        let env = try makeEnvironment(appUserID: "user_42") { _ in
            .json(200, Fixtures.subscriber(appUserID: "user_42", premiumActive: true))
        }
        let offer = StoreOffer(store: .apple, kind: .winBack, productID: "com.acme.premium.annual", offerIdentifier: "winback_1")
        _ = try await env.monaryo.purchase(package: annualPackage(), offer: offer)
        #expect(env.store.receivedOptions.first?.offer == .winBack(offerID: "winback_1"))
        #expect(env.transport.requests.allSatisfy { $0.url.path != "/sdk/v1/offers/sign" })
    }

    @Test("Teklif kodu, Google teklifi ve ürün uyuşmazlığı offer_not_supported döndürür")
    func unsupportedOffers() async throws {
        let env = try makeEnvironment(appUserID: "user_42") { _ in .json(200, "{}") }
        let cases = [
            StoreOffer(store: .apple, kind: .offerCode, productID: "com.acme.premium.annual", offerIdentifier: "kod"),
            StoreOffer(store: .google, kind: .developerOffer, productID: "com.acme.premium.annual", offerIdentifier: "intro"),
            StoreOffer(store: .apple, kind: .promotional, productID: "com.acme.other", offerIdentifier: "comeback50"),
        ]
        for offer in cases {
            do {
                _ = try await env.monaryo.purchase(package: annualPackage(), offer: offer)
                Issue.record("Hata bekleniyordu: \(offer.kind.rawValue)")
            } catch let error as MonaryoError {
                #expect(error.code == "offer_not_supported")
                guard case .client(let clientError) = error else {
                    Issue.record("client hatası bekleniyordu")
                    continue
                }
                #expect(clientError.code == .offerNotSupported)
            }
        }
        #expect(env.transport.requests.isEmpty)
        #expect(env.store.receivedOptions.isEmpty)
    }

    @Test("Sunucu offer_not_eligible döndürürse satın alma başlatılmaz")
    func notEligible() async throws {
        let env = try makeEnvironment(appUserID: "user_42") { _ in
            .json(403, Fixtures.errorBody(status: 403, code: "offer_not_eligible"))
        }
        do {
            _ = try await env.monaryo.purchase(package: annualPackage(), offer: OfferFixtures.promotional)
            Issue.record("Hata bekleniyordu")
        } catch let error as MonaryoError {
            #expect(error.knownCode == .offerNotEligible)
            #expect(error.status == 403)
        }
        #expect(env.store.receivedOptions.isEmpty)
    }

    @Test("JWS yoksa eski imza parametreleri kullanılır; JWS varsa promotionalOffer(_:compactJWS:)")
    func storeKitOptionMapping() throws {
        let legacy = try JSONDecoder().decode(PromotionalOfferSignature.self, from: Data(OfferFixtures.signatureJSON(jws: nil).utf8))
        #expect(legacy.jws == nil)
        #expect(UUID(uuidString: legacy.nonce) != nil)
        #expect(Data(base64Encoded: legacy.signature) != nil)
        let modern = try JSONDecoder().decode(PromotionalOfferSignature.self, from: Data(OfferFixtures.signatureJSON(jws: "a.b.c").utf8))
        #expect(modern.jws == "a.b.c")
    }
}

@Suite("Test Store (sözleşme 3.9)")
struct TestStoreTests {
    @Test("Teklifler mağazaya gitmeden fiyatsız Test Store ürünleriyle döner")
    func offeringsWithoutStore() async throws {
        let env = try makeEnvironment(appUserID: "user_42", useTestStore: true) { _ in .json(200, Fixtures.offeringsJSON) }
        let offerings = try await env.monaryo.offerings()
        let current = try #require(offerings.current)
        // Sahte mağazada aylık ürün yok; Test Store'da yine de listelenir.
        #expect(current.availablePackages.map(\.identifier) == ["$annual", "$monthly"])
        let annual = try #require(current.annual)
        #expect(annual.storeProduct.isTestStoreProduct)
        #expect(!annual.storeProduct.hasPrice)
        #expect(annual.storeProduct.productIdentifier == "com.acme.premium.annual")
        #expect(annual.storeProduct.localizedTitle == "com.acme.premium.annual")
        #expect(annual.storeProduct.price == 0)
        #expect(annual.storeProduct.localizedPriceString.isEmpty)
        #expect(annual.storeProduct.currencyCode == nil)
        #expect(annual.storeProduct.subscriptionPeriod == SubscriptionPeriodInfo(value: 1, unit: .year))
        #expect(env.store.productRequestCount == 0)
        #expect(env.monaryo.usesTestStore)
    }

    @Test("Ürün kimliği: Apple, yoksa Google kimliğinin ':' öncesi; dönem paket kimliğinden")
    func productIdentifierRules() {
        #expect(TestStore.productIdentifier(platformProductIds: ["apple": "a.b", "google": "g:base"]) == "a.b")
        #expect(TestStore.productIdentifier(platformProductIds: ["google": "premium_annual:annual-base"]) == "premium_annual")
        #expect(TestStore.productIdentifier(platformProductIds: ["google": "premium"]) == "premium")
        #expect(TestStore.productIdentifier(platformProductIds: [:]) == nil)
        #expect(TestStore.period(forPackage: "$annual") == "P1Y")
        #expect(TestStore.period(forPackage: "$six_month") == "P6M")
        #expect(TestStore.period(forPackage: "$three_month") == "P3M")
        #expect(TestStore.period(forPackage: "$two_month") == "P2M")
        #expect(TestStore.period(forPackage: "$monthly") == "P1M")
        #expect(TestStore.period(forPackage: "$weekly") == "P1W")
        #expect(TestStore.period(forPackage: "$lifetime") == nil)
        #expect(TestStore.period(forPackage: "ozel") == nil)
    }

    @Test("Satın alma POST /sdk/v1/test-store/purchases'a gider; StoreKit çağrılmaz, dinleyici bilgilendirilir")
    func purchase() async throws {
        let env = try makeEnvironment(appUserID: "user_42", useTestStore: true) { request in
            if request.url.path == "/sdk/v1/offerings" { return .json(200, Fixtures.offeringsJSON) }
            return .json(200, Fixtures.subscriber(appUserID: "user_42", premiumActive: true, extra: OfferFixtures.testStoreTransaction))
        }
        let package = try #require(try await env.monaryo.offerings().current?.annual)
        var iterator = env.monaryo.customerInfoStream.makeAsyncIterator()

        let result = try await env.monaryo.purchase(package: package)
        #expect(result.customerInfo.isEntitlementActive("premium"))
        #expect(result.transactionIdentifier == "test_Q2x")
        #expect(result.productIdentifier == "com.acme.premium.annual")
        #expect(env.store.receivedOptions.isEmpty)

        let request = try #require(env.transport.requests.last)
        #expect(request.method == "POST")
        #expect(request.url.path == "/sdk/v1/test-store/purchases")
        #expect(request.headers["Idempotency-Key"]?.isEmpty == false)
        let body = jsonObject(request.body)
        #expect(body["appUserId"] as? String == "user_42")
        #expect(body["productId"] as? String == "com.acme.premium.annual")
        #expect(body["period"] as? String == "P1Y")
        #expect(body["presentedOfferingId"] as? String == "default")
        #expect(body["priceMicros"] == nil)

        let published = await iterator.next()
        #expect(published?.isEntitlementActive("premium") == true)
    }

    @Test("Ömür boyu pakette period gönderilmez")
    func lifetimeWithoutPeriod() async throws {
        let env = try makeEnvironment(appUserID: "user_42", useTestStore: true) { _ in
            .json(200, Fixtures.subscriber(appUserID: "user_42"))
        }
        let package = Package(
            identifier: "$lifetime",
            offeringIdentifier: "default",
            storeProduct: .testStore(productIdentifier: "com.acme.lifetime", packageIdentifier: "$lifetime")
        )
        _ = try await env.monaryo.purchase(package: package)
        let body = jsonObject(env.transport.requests.first?.body)
        #expect(body["period"] == nil)
        #expect(package.storeProduct.subscriptionPeriod == nil)
    }

    @Test("Geri yükleme bilgiyi sunucudan zorla yeniler; mağaza işlemleri okunmaz")
    func restoreForcesRefresh() async throws {
        let env = try makeEnvironment(appUserID: "user_42", useTestStore: true) { _ in
            .json(200, Fixtures.subscriber(appUserID: "user_42", premiumActive: true))
        }
        env.store.setEntitlements([(id: "1", productID: "com.acme.premium.annual")])
        _ = try await env.monaryo.customerInfo()
        let info = try await env.monaryo.restorePurchases()
        #expect(info.isEntitlementActive("premium"))
        #expect(env.transport.requests.map(\.url.path) == ["/sdk/v1/subscribers/user_42", "/sdk/v1/subscribers/user_42"])
        #expect(env.store.finishedIDs.isEmpty)
    }

    @Test("Test Store'da teklifli satın alma offer_not_supported; kapalıysa test_store_disabled")
    func offersAndDisabled() async throws {
        let env = try makeEnvironment(appUserID: "user_42", useTestStore: true) { _ in
            .json(409, Fixtures.errorBody(status: 409, code: "test_store_disabled"))
        }
        let package = Package(
            identifier: "$annual",
            offeringIdentifier: "default",
            storeProduct: .testStore(productIdentifier: "com.acme.premium.annual", packageIdentifier: "$annual")
        )
        await #expect(throws: MonaryoError.client(.init(
            code: .offerNotSupported,
            message: "Test Store teklifleri desteklemez; teklifsiz purchase(package:) kullanın."
        ))) {
            _ = try await env.monaryo.purchase(package: package, offer: OfferFixtures.promotional)
        }
        do {
            _ = try await env.monaryo.purchase(package: package)
            Issue.record("Hata bekleniyordu")
        } catch let error as MonaryoError {
            #expect(error.knownCode == .testStoreDisabled)
        }
    }

    @Test("Paywall fiyatsız Test Store ürününde yalnız dönemi yazar")
    func paywallPriceLine() {
        let package = Package(
            identifier: "$annual",
            offeringIdentifier: "default",
            storeProduct: .testStore(productIdentifier: "com.acme.premium.annual", packageIdentifier: "$annual")
        )
        let option = PaywallPackageOption(package: package, locale: Locale(identifier: "tr"), badgeKey: nil, showPricePerMonthSetting: true)
        #expect(option.priceLine == "yıl")
        #expect(option.pricePerMonthLine == nil)
    }
}
