import Foundation
import Testing
@testable import MonaryoSwift

@Suite("Teklifler")
struct OfferingsTests {
    @Test("Teklifler mağaza ürünleriyle eşleşir, bulunamayan paket atlanır")
    func mapsOfferings() async throws {
        let env = try makeEnvironment(appUserID: "user_42") { _ in .json(200, Fixtures.offeringsJSON) }
        let offerings = try await env.monaryo.offerings()

        let request = try #require(env.transport.requests.first)
        #expect(request.url.absoluteString == "https://api.test.monaryo.com/sdk/v1/offerings?appUserId=user_42")

        let current = try #require(offerings.current)
        #expect(current.identifier == "default")
        #expect(current.serverDescription == "Standart teklif")
        #expect(offerings["default"]?.identifier == "default")
        // Sahte mağazada yalnız yıllık ürün var; aylık paket atlanmalı.
        #expect(current.availablePackages.map(\.identifier) == ["$annual"])
        let annual = try #require(current.annual)
        #expect(annual.packageType == .annual)
        #expect(annual.localizedPriceString == "$59.99")
        #expect(annual.offeringIdentifier == "default")
        #expect(annual.storeProduct.productIdentifier == "com.acme.premium.annual")
        #expect(current.monthly == nil)
        #expect(annual.webProduct == nil)
    }

    @Test("Web fiyatı pakete bilgi olarak eklenir; yalnız web ürünü olan paket listelenmez")
    func exposesWebProduct() async throws {
        let web = #""products": { "web": { "productId": "premium", "provider": "stripe", "priceMicros": 49990000, "currency": "USD", "period": "P1Y", "trialPeriod": "P7D" } }, "#
        let json = Fixtures.offeringsJSON.replacingOccurrences(of: #""platformProductIds""#, with: web + #""platformProductIds""#)
        let env = try makeEnvironment(appUserID: "user_42") { _ in .json(200, json) }
        let current = try #require(try await env.monaryo.offerings().current)
        #expect(current.availablePackages.map(\.identifier) == ["$annual"])
        #expect(current.annual?.webProduct?.priceMicros == 49_990_000)
        #expect(current.annual?.localizedPriceString == "$59.99")
    }
}

@Suite("Satın alma ve geri yükleme")
struct PurchaseTests {
    private func annualPackage(_ env: TestEnvironment) -> Package {
        Package(identifier: "$annual", offeringIdentifier: "default", storeProduct: FakeStore.defaultProducts[0])
    }

    @Test("finish yalnız Monaryo 200 döndükten sonra çağrılır")
    func finishAfterServerSuccess() async throws {
        let env = try makeEnvironment(appUserID: "user_42") { _ in
            .json(200, Fixtures.subscriber(appUserID: "user_42", premiumActive: true))
        }
        env.store.setOutcome(.success(id: "2000000123", productID: "com.acme.premium.annual"))

        let result = try await env.monaryo.purchase(package: annualPackage(env))

        #expect(env.log.events == [
            "purchase com.acme.premium.annual",
            "http POST /sdk/v1/purchases",
            "finish 2000000123",
        ])
        #expect(result.customerInfo.isEntitlementActive("premium"))
        #expect(result.transactionIdentifier == "2000000123")
        #expect(result.productIdentifier == "com.acme.premium.annual")

        let request = try #require(env.transport.requests.first)
        #expect(request.headers["Idempotency-Key"] == "2000000123")
        let body = jsonObject(request.body)
        #expect(body["appUserId"] as? String == "user_42")
        #expect(body["store"] as? String == "apple")
        #expect(body["signedTransaction"] as? String == "jws-2000000123")
        #expect(body["presentedOfferingId"] as? String == "default")
        #expect(body["priceMicros"] as? Int == 59_990_000)
        #expect(body["currency"] as? String == "USD")

        // Yanıt önbelleğe alındı.
        _ = try await env.monaryo.customerInfo()
        #expect(env.transport.requests.count == 1)
    }

    @Test("Monaryo hata döndürürse finish çağrılmaz")
    func noFinishOnServerError() async throws {
        let env = try makeEnvironment(appUserID: "user_42") { _ in
            .json(422, Fixtures.errorBody(status: 422, code: "store_verification_failed"))
        }
        do {
            _ = try await env.monaryo.purchase(package: annualPackage(env))
            Issue.record("Hata bekleniyordu")
        } catch let error as MonaryoError {
            #expect(error.knownCode == .storeVerificationFailed)
        }
        #expect(env.store.finishedIDs.isEmpty)
    }

    @Test("Ağ hatasında finish çağrılmaz")
    func noFinishOnNetworkError() async throws {
        let env = try makeEnvironment(appUserID: "user_42") { _ in throw URLError(.networkConnectionLost) }
        await #expect(throws: MonaryoError.self) { _ = try await env.monaryo.purchase(package: annualPackage(env)) }
        #expect(env.store.finishedIDs.isEmpty)
    }

    @Test("Kullanıcı iptal ederse purchaseCancelled fırlatılır ve sunucuya gidilmez")
    func cancelled() async throws {
        let env = try makeEnvironment(appUserID: "user_42") { _ in .json(200, "{}") }
        env.store.setOutcome(.cancelled)
        do {
            _ = try await env.monaryo.purchase(package: annualPackage(env))
            Issue.record("Hata bekleniyordu")
        } catch let error as MonaryoError {
            #expect(error == .purchaseCancelled)
        }
        #expect(env.transport.requests.isEmpty)
    }

    @Test("Onay bekleyen satın alma paymentPending fırlatır")
    func pending() async throws {
        let env = try makeEnvironment(appUserID: "user_42") { _ in .json(200, "{}") }
        env.store.setOutcome(.pending)
        await #expect(throws: MonaryoError.paymentPending) { _ = try await env.monaryo.purchase(package: annualPackage(env)) }
        #expect(env.transport.requests.isEmpty)
    }

    @Test("Geri yükleme her işlemi ayrı gönderir, hepsini tamamlar ve son bilgiyi döndürür")
    func restoreSendsEachTransaction() async throws {
        let counter = Counter()
        let env = try makeEnvironment(appUserID: "user_42") { _ in
            let index = counter.increment()
            return .json(200, Fixtures.subscriber(appUserID: "user_42", premiumActive: index == 2))
        }
        env.store.setEntitlements([(id: "t1", productID: "com.acme.premium.annual"), (id: "t2", productID: "com.acme.coins.100")])

        let info = try await env.monaryo.restorePurchases()

        #expect(info.isEntitlementActive("premium"))
        #expect(env.transport.requests.map { $0.headers["Idempotency-Key"] } == ["t1", "t2"])
        #expect(env.transport.requests.allSatisfy { $0.url.path == "/sdk/v1/purchases" })
        #expect(env.transport.requests.map { jsonObject($0.body)["signedTransaction"] as? String } == ["jws-t1", "jws-t2"])
        #expect(jsonObject(env.transport.requests[0].body)["presentedOfferingId"] == nil)
        #expect(env.log.events == [
            "http POST /sdk/v1/purchases", "finish t1",
            "http POST /sdk/v1/purchases", "finish t2",
        ])
    }

    @Test("Geri yüklenecek işlem yoksa abone bilgisi sunucudan alınır")
    func restoreWithoutTransactions() async throws {
        let env = try makeEnvironment(appUserID: "user_42") { _ in .json(200, Fixtures.subscriber(appUserID: "user_42")) }
        let info = try await env.monaryo.restorePurchases()
        #expect(info.appUserID == "user_42")
        #expect(env.transport.requests.map(\.method) == ["GET"])
    }

    @Test("Geri yüklemede başarısız işlem tamamlanmaz, diğerleri tamamlanır ve hata fırlatılır")
    func restorePartialFailure() async throws {
        let env = try makeEnvironment(appUserID: "user_42") { request in
            if request.headers["Idempotency-Key"] == "bad" {
                return .json(422, Fixtures.errorBody(status: 422, code: "product_not_configured"))
            }
            return .json(200, Fixtures.subscriber(appUserID: "user_42"))
        }
        env.store.setEntitlements([(id: "bad", productID: "x"), (id: "good", productID: "y")])

        do {
            _ = try await env.monaryo.restorePurchases()
            Issue.record("Hata bekleniyordu")
        } catch let error as MonaryoError {
            #expect(error.knownCode == .productNotConfigured)
        }
        #expect(env.store.finishedIDs == ["good"])
        #expect(env.transport.requests.count == 2)
    }

    @Test("Transaction.updates ile gelen işlem bildirilir, sonra tamamlanır ve dinleyiciye iletilir")
    func transactionUpdatesAreReported() async throws {
        let env = try makeEnvironment(appUserID: "user_42", observeUpdates: true) { _ in
            .json(200, Fixtures.subscriber(appUserID: "user_42", premiumActive: true))
        }
        var iterator = env.monaryo.customerInfoStream.makeAsyncIterator()
        env.store.emitUpdate(id: "renewal-1", productID: "com.acme.premium.annual")

        let info = await iterator.next()
        #expect(info?.isEntitlementActive("premium") == true)
        let store = env.store
        await waitUntil { store.finishedIDs == ["renewal-1"] }
        #expect(env.log.events == ["http POST /sdk/v1/purchases", "finish renewal-1"])
        #expect(env.transport.requests.first?.headers["Idempotency-Key"] == "renewal-1")
    }

    @Test("Transaction.updates işlemi sunucu hatasında tamamlanmaz")
    func transactionUpdateFailureDoesNotFinish() async throws {
        let env = try makeEnvironment(appUserID: "user_42", observeUpdates: true) { _ in
            .json(422, Fixtures.errorBody(status: 422, code: "store_verification_failed"))
        }
        env.store.emitUpdate(id: "u1", productID: "p")
        let transport = env.transport
        await waitUntil { transport.requests.count == 1 }
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(env.store.finishedIDs.isEmpty)
    }
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    func increment() -> Int {
        lock.lock(); defer { lock.unlock() }
        value += 1
        return value
    }
}
