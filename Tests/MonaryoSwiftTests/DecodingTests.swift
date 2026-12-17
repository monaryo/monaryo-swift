import Foundation
import Testing
@testable import MonaryoSwift

@Suite("JSON çözme")
struct DecodingTests {
    private func date(_ string: String) -> Date {
        MonaryoCoding.parseDate(string)!
    }

    @Test("Sözleşme 3.1 abone yanıtı çözülür")
    func decodesSubscriber() throws {
        let response = try MonaryoCoding.makeAPIDecoder().decode(SubscriberResponse.self, from: Data(Fixtures.subscriberJSON.utf8))
        let info = response.subscriber

        #expect(info.appUserID == "user_42")
        #expect(info.originalAppUserID == "$anon:3f1c…")
        #expect(info.firstSeenAt == date("2026-12-01T10:00:00Z"))
        #expect(info.requestedAt == date("2026-12-12T09:30:00Z"))
        #expect(info.managementURL == URL(string: "https://apps.apple.com/account/subscriptions"))
        #expect(response.transferred == nil)

        let premium = try #require(info.entitlements["premium"])
        #expect(premium.identifier == "premium")
        #expect(premium.isActive)
        #expect(premium.productID == "com.acme.premium.annual")
        #expect(premium.store == .apple)
        #expect(premium.periodType == .normal)
        #expect(premium.purchasedAt == date("2026-12-01T10:05:00Z"))
        #expect(premium.expiresAt == date("2027-12-01T10:05:00Z"))
        #expect(premium.willRenew)
        #expect(!premium.isSandbox)
        #expect(premium.billingIssueDetectedAt == nil)
        #expect(premium.unsubscribeDetectedAt == nil)
        #expect(info.isEntitlementActive("premium"))
        #expect(info.activeEntitlements.keys.sorted() == ["premium"])

        let subscription = try #require(info.subscriptions.first)
        #expect(subscription.productID == "com.acme.premium.annual")
        #expect(subscription.status == .active)
        #expect(subscription.originalPurchasedAt == date("2026-12-01T10:05:00Z"))
        #expect(subscription.priceMicros == 59_990_000)
        #expect(subscription.currency == "USD")

        let nonSubscription = try #require(info.nonSubscriptions.first)
        #expect(nonSubscription.productID == "com.acme.coins.100")
        #expect(nonSubscription.store == .google)
        #expect(nonSubscription.transactionID == "GPA.1234-5678")
        #expect(nonSubscription.purchasedAt == date("2026-12-03T08:00:00Z"))
    }

    @Test("Sözleşme 3.4 teklif yanıtı çözülür")
    func decodesOfferings() throws {
        let response = try MonaryoCoding.makeAPIDecoder().decode(OfferingsResponse.self, from: Data(Fixtures.offeringsJSON.utf8))
        #expect(response.currentOfferingId == "default")
        let offering = try #require(response.offerings.first)
        #expect(offering.identifier == "default")
        #expect(offering.description == "Standart teklif")
        #expect(offering.metadata == [:])
        #expect(offering.packages.map(\.identifier) == ["$annual", "$monthly"])
        #expect(offering.packages[0].platformProductIds["apple"] == "com.acme.premium.annual")
        #expect(offering.packages[1].platformProductIds["google"] == "premium_monthly:monthly-base")
    }

    /// Aylık paketin `products` alanını verilen JSON ile değiştirir.
    private func offerings(products: String) throws -> OfferingsResponse {
        let marker = #""identifier": "$monthly","#
        let json = Fixtures.offeringsJSON.replacingOccurrences(of: marker, with: marker + #" "products": "# + products + ",")
        return try MonaryoCoding.makeAPIDecoder().decode(OfferingsResponse.self, from: Data(json.utf8))
    }

    @Test("Web ürünü (sözleşme 3.11.1) çözülür ve önbellek biçiminde korunur")
    func decodesWebProduct() throws {
        let response = try offerings(products: #"""
        { "apple": { "productId": "a" }, "google": null, "web": { "productId": "premium_monthly", "provider": "mollie",
          "priceMicros": 9990000, "currency": "USD", "period": "P1M", "trialPeriod": null } }
        """#)
        let expected = WebProduct(
            productId: "premium_monthly", provider: "mollie", priceMicros: 9_990_000, currency: "USD", period: "P1M", trialPeriod: nil
        )
        #expect(response.offerings[0].packages[0].products == nil)
        #expect(response.offerings[0].packages[1].products?.web == expected)
        let cached = try JSONDecoder().decode(OfferingsResponse.self, from: JSONEncoder().encode(response))
        #expect(cached.offerings[0].packages[1].products?.web == expected)
    }

    @Test("Boş ya da bozuk web ürünü teklifleri bozmaz", arguments: [
        "null", "7", "[]", "{}", #"{ "web": null }"#, #"{ "web": "x" }"#, #"{ "web": { "productId": "p" } }"#,
        #"{ "web": { "productId": "p", "provider": "stripe", "priceMicros": "9", "currency": "USD" } }"#,
        #"{ "web": { "productId": "p", "provider": "stripe", "priceMicros": -1, "currency": "USD" } }"#,
    ])
    func ignoresMalformedWebProduct(products: String) throws {
        let response = try offerings(products: products)
        #expect(response.offerings[0].packages.count == 2)
        #expect(response.offerings[0].packages[1].products?.web == nil)
    }

    @Test("Web mağazaları çözülür; tanınmayan mağaza unknown olur")
    func decodesWebStores() throws {
        let stores = try JSONDecoder().decode([Store].self, from: Data(#"["stripe","paddle","iyzico","mollie","apple"]"#.utf8))
        #expect(stores == [.stripe, .paddle, .iyzico, .unknown, .apple])
        #expect(stores.map(\.isWeb) == [true, true, true, false, false])
    }

    @Test("identify yanıtı ve transferred alanı çözülür")
    func decodesIdentifyAndTransferred() throws {
        let identify = try MonaryoCoding.makeAPIDecoder().decode(
            IdentifyResponse.self,
            from: Data(Fixtures.subscriber(appUserID: "user_42", extra: #", "created": true"#).utf8)
        )
        #expect(identify.created)
        #expect(identify.subscriber.appUserID == "user_42")

        let purchase = try MonaryoCoding.makeAPIDecoder().decode(
            SubscriberResponse.self,
            from: Data(Fixtures.subscriber(appUserID: "user_42", extra: #", "transferred": false"#).utf8)
        )
        #expect(purchase.transferred == false)
    }

    @Test("Bilinmeyen enum değerleri ve kesirli saniyeler hata vermez")
    func toleratesUnknownValues() throws {
        let json = #"""
        { "subscriber": { "appUserId": "u", "requestedAt": "2026-12-12T09:30:00.123Z",
          "entitlements": { "pro": { "identifier": "pro", "isActive": false, "productId": "p", "store": "galaxy", "periodType": "promo" } },
          "subscriptions": [ { "productId": "p", "store": "apple", "status": "on_hold", "periodType": "trial" } ] } }
        """#
        let info = try MonaryoCoding.makeAPIDecoder().decode(SubscriberResponse.self, from: Data(json.utf8)).subscriber
        #expect(info.originalAppUserID == "u")
        #expect(info.entitlements["pro"]?.store == .unknown)
        #expect(info.entitlements["pro"]?.periodType == .unknown)
        #expect(info.subscriptions.first?.status == .unknown)
        #expect(info.subscriptions.first?.periodType == .trial)
        #expect(info.nonSubscriptions.isEmpty)
        #expect(info.activeEntitlements.isEmpty)
    }

    @Test("Önbellek kodlaması gidiş-dönüşte aynı değeri verir")
    func cacheRoundTrip() throws {
        let info = try MonaryoCoding.makeAPIDecoder().decode(SubscriberResponse.self, from: Data(Fixtures.subscriberJSON.utf8)).subscriber
        let data = try JSONEncoder().encode(info)
        let decoded = try JSONDecoder().decode(CustomerInfo.self, from: data)
        #expect(decoded == info)
    }

    @Test("Satın alma gövdesi sözleşme alan adlarını kullanır")
    func encodesPurchaseRequest() throws {
        let body = ApplePurchaseRequest(
            appUserId: "user_42",
            signedTransaction: "jws",
            presentedOfferingId: "default",
            priceMicros: 59_990_000,
            currency: "USD"
        )
        let object = jsonObject(try MonaryoCoding.makeAPIEncoder().encode(body))
        #expect(object["appUserId"] as? String == "user_42")
        #expect(object["store"] as? String == "apple")
        #expect(object["signedTransaction"] as? String == "jws")
        #expect(object["presentedOfferingId"] as? String == "default")
        #expect(object["priceMicros"] as? Int == 59_990_000)
        #expect(object["currency"] as? String == "USD")

        let minimal = jsonObject(try MonaryoCoding.makeAPIEncoder().encode(
            ApplePurchaseRequest(appUserId: "u", signedTransaction: "j", presentedOfferingId: nil, priceMicros: 1, currency: nil)
        ))
        #expect(Set(minimal.keys) == ["appUserId", "store", "signedTransaction"])
    }

    @Test("Fiyat mikro birime doğru çevrilir")
    func priceMicros() {
        #expect(FakeStore.defaultProducts[0].priceMicros == 59_990_000)
    }
}

@Suite("Hata gövdesi")
struct ErrorDecodingTests {
    @Test("Sözleşmedeki hata gövdesi code/status/traceId/fields ile çözülür")
    func decodesErrorBody() {
        let error = APIClient.decodeError(.json(422, Fixtures.validationErrorJSON))
        #expect(error.status == 422)
        #expect(error.code == "validation_failed")
        #expect(error.title == "Unprocessable Entity")
        #expect(error.detail == "")
        #expect(error.fields == ["appUserId": "required"])
        #expect(error.traceId == "6a94…")

        let monaryoError = MonaryoError.server(error)
        #expect(monaryoError.code == "validation_failed")
        #expect(monaryoError.status == 422)
        #expect(monaryoError.traceId == "6a94…")
        #expect(monaryoError.knownCode == .validationFailed)
        #expect(monaryoError.fields["appUserId"] == "required")
    }

    @Test("JSON olmayan hata gövdesinde HTTP durumu korunur")
    func nonJSONBody() {
        let error = APIClient.decodeError(HTTPResponse(statusCode: 500, body: Data("<html>".utf8)))
        #expect(error.status == 500)
        #expect(error.code == "unexpected_response")
        #expect(error.traceId == nil)
    }

    @Test("Sunucu hatası API çağrısından MonaryoError olarak fırlatılır")
    func serverErrorIsThrown() async throws {
        let env = try makeEnvironment(appUserID: "user_42") { _ in
            .json(401, Fixtures.errorBody(status: 401, code: "invalid_api_key", traceId: "abc"))
        }
        do {
            _ = try await env.monaryo.customerInfo()
            Issue.record("Hata bekleniyordu")
        } catch let error as MonaryoError {
            #expect(error.knownCode == .invalidApiKey)
            #expect(error.status == 401)
            #expect(error.traceId == "abc")
        }
    }

    @Test("Yerel hataların kodları")
    func localCodes() {
        #expect(MonaryoError.purchaseCancelled.code == "purchase_cancelled")
        #expect(MonaryoError.network(URLError(.notConnectedToInternet)).code == "network_error")
        #expect(MonaryoError.invalidConfiguration(reason: "x").code == "invalid_configuration")
        #expect(MonaryoError.purchaseCancelled.status == nil)
        #expect(MonaryoError.purchaseCancelled.traceId == nil)
    }
}
