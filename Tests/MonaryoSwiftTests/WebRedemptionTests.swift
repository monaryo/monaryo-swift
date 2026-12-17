import Foundation
import Testing
@testable import MonaryoSwift

@Suite("Web satın almasını bağlama (sözleşme 3.16)")
struct WebRedemptionTests {
    private func failure(_ body: () async throws -> Void) async throws -> MonaryoError {
        do {
            try await body()
        } catch let error as MonaryoError {
            return error
        }
        Issue.record("hata bekleniyordu")
        throw CancellationError()
    }

    @Test("Kodu o anki kullanıcıyla gönderir; yanıt önbelleğe ve dinleyicilere gider")
    func redeems() async throws {
        let env = try makeEnvironment(appUserID: "user_42", entitlementVerification: .disabled) { _ in
            .json(200, Fixtures.subscriber(appUserID: "user_42", premiumActive: true))
        }
        var stream = env.monaryo.customerInfoStream.makeAsyncIterator()
        let info = try await env.monaryo.redeemWebPurchase(" abcd-efgh-jkmn-pqrs ")
        #expect(info.entitlements["premium"]?.isActive == true)
        #expect(await stream.next() == info)
        #expect(try await env.monaryo.customerInfo() == info)

        let requests = env.transport.requests
        #expect(requests.count == 1)
        #expect(requests[0].method == "POST")
        #expect(requests[0].url.path == "/sdk/v1/web-redemptions")
        let body = jsonObject(requests[0].body)
        #expect(body["appUserId"] as? String == "user_42")
        #expect(body["code"] as? String == "abcd-efgh-jkmn-pqrs")
    }

    @Test("Uygulamayı açan adresten kodu alır", arguments: [
        "acme://kullan?monaryo_code=ABCD-EFGH-JKMN-PQRS",
        "https://acme.example/app?x=1&monaryo_code=ABCD-EFGH-JKMN-PQRS&y=2#son",
    ])
    func readsURL(url: String) async throws {
        let env = try makeEnvironment(appUserID: "user_42", entitlementVerification: .disabled) { _ in
            .json(200, Fixtures.subscriber(appUserID: "user_42"))
        }
        try await env.monaryo.redeemWebPurchase(url)
        #expect(jsonObject(env.transport.requests[0].body)["code"] as? String == "ABCD-EFGH-JKMN-PQRS")
    }

    @Test("Kod yoksa istek gönderilmez", arguments: ["", "  ", "acme://kullan", "acme://kullan?monaryo_code=&x=1"])
    func rejectsMissingCode(value: String) async throws {
        let env = try makeEnvironment(entitlementVerification: .disabled) { _ in .json(200, "{}") }
        let error = try await failure { try await env.monaryo.redeemWebPurchase(value) }
        #expect(error.code == "validation_failed")
        #expect(error.fields == ["code": "required"])
        #expect(env.transport.requests.isEmpty)
    }

    @Test("Ağ kesilirse aynı kod yeniden gönderilir; kullanılmış kod önbelleği değiştirmez")
    func retriesAndReportsUsedCode() async throws {
        let queue = ResponseQueue([
            .failure(URLError(.timedOut)),
            .success(.json(409, Fixtures.errorBody(status: 409, code: "redemption_code_used"))),
            .success(.json(200, Fixtures.subscriber(appUserID: "user_42"))),
        ])
        let env = try makeEnvironment(appUserID: "user_42", entitlementVerification: .disabled) { _ in try queue.next() }
        let error = try await failure { try await env.monaryo.redeemWebPurchase("ABCD-EFGH-JKMN-PQRS") }
        #expect(error.code == "redemption_code_used")
        #expect(env.transport.requests.count == 2)
        #expect(env.transport.requests[0].body == env.transport.requests[1].body)
        _ = try await env.monaryo.customerInfo()
        #expect(env.transport.requests.count == 3)
    }
}
