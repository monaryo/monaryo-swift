import Foundation
import Testing
@testable import MonaryoSwift

@Suite("Oyun cüzdanı (sözleşme 3.10)")
struct WalletTests {
    static let wallet = #"""
    { "appUserId": "user_42", "balances": [
      { "currency": "coins", "name": "Altın", "balance": 0, "updatedAt": null },
      { "currency": "gems", "name": "Gems", "balance": 9007199254740993, "updatedAt": "2026-12-12T09:30:00Z" } ] }
    """#
    static let operation = #"""
    { "appUserId": "user_42", "transaction": { "id": "t1", "currency": "gems", "amount": -50, "reason": "spend",
      "balanceAfter": 300, "reference": "sword", "createdAt": "2026-12-12T09:31:00Z" },
      "balance": { "currency": "gems", "balance": 300 } }
    """#

    private func failure(_ body: () async throws -> Void) async throws -> MonaryoError {
        do {
            try await body()
        } catch let error as MonaryoError {
            return error
        }
        Issue.record("hata bekleniyordu")
        throw CancellationError()
    }

    @Test("Bakiyeleri 64 bit okur; ağ yoksa eski değeri döndürmez")
    func readsWallet() async throws {
        let env = try makeEnvironment(appUserID: "user_42", entitlementVerification: .disabled) { _ in .json(200, Self.wallet) }
        let wallet = try await env.monaryo.wallet()
        #expect(wallet.appUserID == "user_42")
        #expect(wallet.balances.map(\.balance) == [0, 9_007_199_254_740_993])
        #expect(wallet.balances[0].updatedAt == nil)
        #expect(wallet.balances[1].updatedAt != nil)
        #expect(wallet.verification == .notRequested)
        let request = try #require(env.transport.requests.first)
        #expect(request.method == "GET")
        #expect(request.url.path == "/sdk/v1/subscribers/user_42/wallet")
        env.transport.setHandler { _ in throw URLError(.notConnectedToInternet) }
        #expect(try await failure { _ = try await env.monaryo.wallet() }.code == "network_error")
    }

    @Test("Tamsayı olmayan bakiye yuvarlanmadan reddedilir")
    func rejectsNonIntegerBalance() async throws {
        let env = try makeEnvironment(entitlementVerification: .disabled) { _ in
            .json(200, Self.wallet.replacingOccurrences(of: "9007199254740993", with: "1.5"))
        }
        #expect(try await failure { _ = try await env.monaryo.wallet() }.code == "decoding_failed")
    }

    @Test("Harcama: gövde, yeni anahtar ve sonuç")
    func spends() async throws {
        let env = try makeEnvironment(appUserID: "user_42", entitlementVerification: .disabled) { _ in .json(200, Self.operation) }
        let result = try await env.monaryo.spendCurrency("gems", amount: 50, reference: "sword")
        #expect(result.balance == 300)
        #expect(result.transaction.amount == -50)
        #expect(result.transaction.reason == .spend)
        #expect(result.transaction.store == nil)
        try await env.monaryo.spendCurrency("gems", amount: 50)
        let requests = env.transport.requests
        #expect(requests[0].method == "POST")
        #expect(requests[0].url.path == "/sdk/v1/subscribers/user_42/wallet/spend")
        let body = jsonObject(requests[0].body)
        #expect(body["currency"] as? String == "gems")
        #expect(body["amount"] as? Int == 50)
        #expect(body["reference"] as? String == "sword")
        #expect(jsonObject(requests[1].body)["reference"] == nil)
        let keys = requests.compactMap { $0.headers["Idempotency-Key"] }
        #expect(keys.count == 2 && keys[0] != keys[1])
        #expect(UUID(uuidString: keys[0]) != nil)
    }

    @Test("Köprüler için sözleşme biçiminde kodlanır ve geri okunur")
    func codable() throws {
        let operation = try MonaryoCoding.makeAPIDecoder().decode(WalletOperation.self, from: Data(Self.operation.utf8))
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(operation)
        let object = jsonObject(data)
        #expect((object["balance"] as? [String: Any])?["balance"] as? Int == 300)
        #expect((object["transaction"] as? [String: Any])?["createdAt"] as? String == "2026-12-12T09:31:00Z")
        #expect(object["verification"] as? String == "notRequested")
        #expect(try MonaryoCoding.makeAPIDecoder().decode(WalletOperation.self, from: data) == operation)
    }

    @Test("5xx ve ağ hatasında aynı anahtarla yeniden dener")
    func retriesWithSameKey() async throws {
        let queue = ResponseQueue([.success(.json(503, "{}")), .failure(URLError(.timedOut)), .success(.json(200, Self.operation))])
        let env = try makeEnvironment(entitlementVerification: .disabled) { _ in try queue.next() }
        try await env.monaryo.spendCurrency("gems", amount: 50)
        let keys = env.transport.requests.map { $0.headers["Idempotency-Key"] }
        #expect(keys.count == 3)
        #expect(Set(keys).count == 1)
        #expect(env.sleeps.sleeps.count == 2)
    }

    @Test("Belirsiz sonuçta anahtar hatadan okunur ve yinelenir")
    func ambiguousResult() async throws {
        let outcomes: [(Result<HTTPResponse, URLError>, String)] = [
            (.failure(URLError(.networkConnectionLost)), "network_error"),
            (.success(.json(503, Fixtures.errorBody(status: 503, code: "store_unavailable"))), "store_unavailable"),
            (.success(.json(200, "{}")), "decoding_failed"),
        ]
        for (outcome, code) in outcomes {
            let env = try makeEnvironment(entitlementVerification: .disabled) { _ in try outcome.get() }
            let error = try await failure { try await env.monaryo.spendCurrency("gems", amount: 50) }
            #expect(error.code == code)
            let key = try #require(error.idempotencyKey)
            #expect(key == env.transport.requests[0].headers["Idempotency-Key"])
            env.transport.setHandler { _ in .json(200, Self.operation) }
            try await env.monaryo.spendCurrency("gems", amount: 50, idempotencyKey: key)
            #expect(env.transport.requests.last?.headers["Idempotency-Key"] == key)
        }
    }

    @Test("Sunucu ret kodları yeniden denenmeden taşınır", arguments: [
        (409, "insufficient_balance"), (403, "client_spend_disabled"), (404, "currency_not_found"), (409, "idempotency_key_reused"),
    ])
    func rejections(status: Int, code: String) async throws {
        let env = try makeEnvironment(entitlementVerification: .disabled) { _ in .json(status, Fixtures.errorBody(status: status, code: code)) }
        let error = try await failure { try await env.monaryo.spendCurrency("gems", amount: 50, idempotencyKey: "order-1") }
        #expect(error.status == status)
        #expect(error.knownCode?.rawValue == code)
        #expect(error.idempotencyKey == "order-1")
        #expect(env.transport.requests.count == 1)
    }

    @Test("Geçersiz girdi istek gönderilmeden reddedilir")
    func validation() async throws {
        let env = try makeEnvironment(entitlementVerification: .disabled) { _ in .json(200, Self.operation) }
        for amount: Int64 in [0, -1, 1_000_000_001] {
            let error = try await failure { try await env.monaryo.spendCurrency("gems", amount: amount) }
            #expect(error.code == "validation_failed")
            #expect(error.fields == ["amount": "invalid"])
        }
        for key in ["", " a", "ş", "a\nb", String(repeating: "x", count: 201)] {
            let error = try await failure { try await env.monaryo.spendCurrency("gems", amount: 1, idempotencyKey: key) }
            #expect(error.fields == ["Idempotency-Key": "invalid"])
        }
        #expect(try await failure { _ = try await env.monaryo.walletTransactions(limit: 201) }.fields == ["limit": "invalid"])
        #expect(env.transport.requests.isEmpty)
    }

    @Test("İşlem geçmişi sayfalanır; bilinmeyen reason ve mağaza ham değeriyle korunur")
    func paging() async throws {
        let queue = ResponseQueue([
            .success(.json(200, #"""
            { "transactions": [ { "id": "t2", "currency": "gems", "amount": 100, "reason": "season_bonus", "balanceAfter": 400,
              "store": "epic", "storeTransactionId": "2000", "createdAt": "2026-12-12T09:31:00Z" } ], "nextCursor": "17" }
            """#)),
            .success(.json(200, #"{ "transactions": [] }"#)),
        ])
        let env = try makeEnvironment(appUserID: "user_42", entitlementVerification: .disabled) { _ in try queue.next() }
        let first = try await env.monaryo.walletTransactions(currency: "gems", limit: 1)
        #expect(first.transactions[0].reason.rawValue == "season_bonus")
        #expect(first.transactions[0].store == .unknown)
        #expect(first.transactions[0].storeIdentifier == "epic")
        #expect(first.nextCursor == "17")
        let second = try await env.monaryo.walletTransactions(currency: "gems", limit: 1, cursor: first.nextCursor)
        #expect(second.transactions.isEmpty && second.nextCursor == nil)
        #expect(env.transport.requests.map { $0.url.query } == ["currency=gems&limit=1", "currency=gems&limit=1&cursor=17"])
    }

    @Test("İmza: geçerli yanıt verified, değiştirilmiş bakiye enforced kipte reddedilir")
    func signatures() async throws {
        let vectors = try SignatureVectors.load()
        let signer = try TestSigner(seedBase64: vectors.testSeed)
        let clock = TestClock()
        func environment(_ mode: EntitlementVerificationMode, handler: @escaping MockTransport.Handler) throws -> TestEnvironment {
            try makeEnvironment(appUserID: "user_42", clock: clock, entitlementVerification: mode,
                                signingPublicKeys: [signer.publicKeyBase64], handler: handler)
        }
        let good = try environment(.enforced) { request in
            let body = request.method == "POST" ? Self.operation
                : request.url.path.hasSuffix("/transactions") ? #"{ "transactions": [] }"# : Self.wallet
            return signer.respond(to: request, status: 200, body: body, at: clock.now)
        }
        #expect(try await good.monaryo.wallet().verification == .verified)
        #expect(try await good.monaryo.spendCurrency("gems", amount: 50).verification == .verified)
        #expect(try await good.monaryo.walletTransactions(limit: 5).verification == .verified)

        let tampered: MockTransport.Handler = { request in
            let signed = signer.respond(to: request, status: 200, body: Self.operation, at: clock.now)
            let body = Self.operation.replacingOccurrences(of: "300", with: "999")
            return HTTPResponse(statusCode: 200, headers: signed.headers, body: Data(body.utf8))
        }
        let error = try await failure { try await environment(.enforced, handler: tampered).monaryo.spendCurrency("gems", amount: 50) }
        #expect(error.code == "signature_verification_failed")
        #expect(error.idempotencyKey != nil)
        #expect(try await environment(.informational, handler: tampered).monaryo.spendCurrency("gems", amount: 50).verification == .failed)
    }
}
