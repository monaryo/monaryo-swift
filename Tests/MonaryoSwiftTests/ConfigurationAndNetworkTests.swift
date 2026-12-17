import Foundation
import Testing
@testable import MonaryoSwift

@Suite("Yapılandırma ve anahtar doğrulama")
struct ConfigurationTests {
    private func make(apiKey: String, appUserID: String? = nil, baseURL: String = "https://api.monaryo.com") throws -> Monaryo {
        try Monaryo(
            apiKey: apiKey,
            appUserID: appUserID,
            baseURL: URL(string: baseURL)!,
            transport: MockTransport { _ in .json(200, "{}") },
            store: FakeStore(log: EventLog()),
            keyValueStore: InMemoryKeyValueStore(),
            observeTransactionUpdates: false
        )
    }

    @Test("msk_ gizli anahtarı reddedilir")
    func rejectsSecretKey() {
        #expect(throws: MonaryoError.self) { try make(apiKey: "msk_live_abc") }
        do {
            _ = try make(apiKey: "msk_live_abc")
        } catch let error as MonaryoError {
            #expect(error.code == "invalid_configuration")
        } catch {
            Issue.record("Beklenmeyen hata: \(error)")
        }
    }

    @Test("Monaryo.configure da msk_ anahtarını reddeder")
    func publicConfigureRejectsSecretKey() {
        #expect(throws: MonaryoError.self) { try Monaryo.configure(apiKey: "msk_test_1") }
    }

    @Test("Boş, öneksiz ya da boşluklu anahtarlar reddedilir", arguments: ["", "   ", "abc", "mpk_", " mpk_abc", "pk_abc"])
    func rejectsInvalidKeys(key: String) {
        #expect(throws: MonaryoError.self) { try make(apiKey: key) }
    }

    @Test("mpk_ anahtarı kabul edilir")
    func acceptsPublicKey() throws {
        _ = try make(apiKey: "mpk_live_abc")
    }

    @Test("Geçersiz appUserID reddedilir", arguments: ["", "kullanıcı", "a b", String(repeating: "a", count: 129), "$anon:not-a-uuid"])
    func rejectsInvalidAppUserID(id: String) {
        #expect(throws: MonaryoError.self) { try make(apiKey: "mpk_x", appUserID: id) }
    }

    @Test("Geçerli appUserID kabul edilir", arguments: ["user_42", "a", "x.y:z@e-f", String(repeating: "a", count: 128)])
    func acceptsValidAppUserID(id: String) throws {
        _ = try make(apiKey: "mpk_x", appUserID: id)
    }

    @Test("http/https dışındaki temel adres reddedilir")
    func rejectsInvalidBaseURL() {
        #expect(throws: MonaryoError.self) { try make(apiKey: "mpk_x", baseURL: "ftp://api.monaryo.com") }
    }
}

@Suite("İstek biçimi ve yeniden deneme")
struct NetworkTests {
    @Test("Her istekte zorunlu başlıklar ve yüzde-kodlanmış yol bulunur")
    func headersAndPath() async throws {
        let env = try makeEnvironment(appUserID: "user@x:1") { request in
            .json(200, Fixtures.subscriber(appUserID: "user@x:1"))
        }
        _ = try await env.monaryo.customerInfo()

        let request = try #require(env.transport.requests.first)
        #expect(request.method == "GET")
        #expect(request.url.absoluteString == "https://api.test.monaryo.com/sdk/v1/subscribers/user%40x%3A1")
        #expect(request.headers["Authorization"] == "Bearer mpk_test_123")
        #expect(request.headers["X-Monaryo-SDK"] == "swift/1.4.0")
        #expect(request.headers["X-Monaryo-Platform"] == "macos")
        #expect(request.timeout == 15)
        #expect(request.body == nil)
    }

    @Test("Anonim kimlik URL'de yüzde-kodlanır")
    func encodesAnonymousID() {
        #expect(APIClient.encodePathSegment("$anon:3f1c-ab") == "%24anon%3A3f1c-ab")
    }

    @Test("503 iki kez sonra 200: üç deneme ve iki bekleme")
    func retriesThenSucceeds() async throws {
        let queue = ResponseQueue([
            .success(.json(503, Fixtures.errorBody(status: 503, code: "store_unavailable"))),
            .success(.json(503, Fixtures.errorBody(status: 503, code: "store_unavailable"))),
            .success(.json(200, Fixtures.subscriber(appUserID: "user_42"))),
        ])
        let env = try makeEnvironment(appUserID: "user_42") { _ in try queue.next() }
        let info = try await env.monaryo.customerInfo()
        #expect(info.appUserID == "user_42")
        #expect(env.transport.requests.count == 3)
        #expect(env.sleeps.sleeps.count == 2)
        // Üstel artış: ikinci bekleme ilkinden uzun.
        #expect(env.sleeps.sleeps[1] > env.sleeps.sleeps[0])
    }

    @Test("Yeniden denenebilir durumlar en çok 3 deneme yapar", arguments: [429, 502, 503, 504])
    func stopsAfterThreeAttempts(status: Int) async throws {
        let env = try makeEnvironment(appUserID: "user_42") { _ in
            .json(status, Fixtures.errorBody(status: status, code: "x"))
        }
        await #expect(throws: MonaryoError.self) { _ = try await env.monaryo.customerInfo(forceRefresh: true) }
        #expect(env.transport.requests.count == 3)
        #expect(env.sleeps.sleeps.count == 2)
    }

    @Test("Diğer durumlar yeniden denenmez", arguments: [400, 401, 403, 404, 409, 422, 500])
    func doesNotRetry(status: Int) async throws {
        let env = try makeEnvironment(appUserID: "user_42") { _ in
            .json(status, Fixtures.errorBody(status: status, code: "x"))
        }
        await #expect(throws: MonaryoError.self) { _ = try await env.monaryo.customerInfo() }
        #expect(env.transport.requests.count == 1)
        #expect(env.sleeps.sleeps.isEmpty)
    }

    @Test("Retry-After başlığına uyulur")
    func honorsRetryAfter() async throws {
        let queue = ResponseQueue([
            .success(.json(429, Fixtures.errorBody(status: 429, code: "rate_limited"), headers: ["Retry-After": "3"])),
            .success(.json(200, Fixtures.subscriber(appUserID: "user_42"))),
        ])
        let env = try makeEnvironment(appUserID: "user_42") { _ in try queue.next() }
        _ = try await env.monaryo.customerInfo()
        #expect(env.sleeps.sleeps == [3_000_000_000])
    }

    @Test("Geri çekilme süresi üstel artar ve üst sınırı aşmaz")
    func backoffBounds() {
        for attempt in 1...6 {
            let expected = min(APIClient.maxDelay, APIClient.baseDelay * pow(2, Double(attempt - 1)))
            let value = Double(APIClient.backoffNanoseconds(attempt: attempt, retryAfter: nil)) / 1_000_000_000
            #expect(value >= expected)
            #expect(value <= expected * 1.2 + 0.000_001)
        }
    }
}
