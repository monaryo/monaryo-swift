import Foundation
import Testing
@testable import MonaryoSwift

@Suite("İmzalı yanıt doğrulama (sözleşme 3.7)")
struct SignatureVerificationTests {
    private static let subscriberPath = "/sdk/v1/subscribers/user_42"

    // MARK: - Test vektörleri

    @Test("Vektör dosyasındaki açık anahtarın kimliği ve test tohumu tutarlı")
    func vectorKeyIdentity() throws {
        let vectors = try SignatureVectors.load()
        let publicKey = try #require(ResponseSignature.decodePublicKey(vectors.publicKey))
        #expect(ResponseSignature.keyID(for: publicKey) == vectors.keyId)
        let signer = try TestSigner(seedBase64: vectors.testSeed)
        #expect(signer.keyID == vectors.keyId)
        #expect(signer.publicKeyBase64 == vectors.publicKey)
    }

    @Test("İleti ve gövde özeti vektörlerle birebir aynı; 3 geçerli, 2 geçersiz vaka")
    func vectorCases() async throws {
        let vectors = try SignatureVectors.load()
        #expect(vectors.cases.count == 5)
        #expect(vectors.cases.filter(\.valid).count == 3)

        for vector in vectors.cases {
            let body = Data(vector.body.utf8)
            #expect(ResponseSignature.sha256Hex(body) == vector.bodySha256, "\(vector.name)")
            let message = ResponseSignature.message(
                keyID: vector.keyId,
                nonce: vector.nonce.isEmpty ? nil : vector.nonce,
                method: vector.method,
                pathAndQuery: vector.pathAndQuery,
                status: vector.status,
                timestamp: vector.timestamp,
                body: body
            )
            #expect(String(decoding: message, as: UTF8.self) == vector.message, "\(vector.name)")

            // Doğrulayıcı, isteği gönderen SDK gibi: yol URL'den, nonce kendi ürettiğinden gelir.
            let keys = SigningKeyResolver(
                embeddedKeys: try SigningKeyResolver.embeddedKeyMap([vectors.publicKey]),
                store: InMemoryKeyValueStore(),
                now: { vectors.date },
                fetcher: { throw URLError(.notConnectedToInternet) }
            )
            let verifier = ResponseVerifier(mode: .informational, keys: keys, now: { vectors.date })
            let request = HTTPRequest(
                method: vector.method,
                url: try #require(URL(string: "https://api.monaryo.com" + vector.pathAndQuery))
            )
            // Geçersiz vakalarda imza özgün (subscriber_get) yanıta aittir.
            let response = HTTPResponse(statusCode: vector.status, headers: [
                "X-Monaryo-Signature": vector.signature,
                "X-Monaryo-Signature-Key-Id": vector.keyId,
                "X-Monaryo-Signature-Timestamp": vector.timestamp,
            ], body: body)
            let result = await verifier.verify(
                request: request,
                nonce: vector.nonce.isEmpty ? nil : vector.nonce,
                response: response
            )
            #expect(result == (vector.valid ? .verified : .failed), "\(vector.name)")
        }
    }

    @Test("Gönderilen yol: yüzde kodlu yol, ham sorgu ve temel adresin yol öneki")
    func pathAndQuery() throws {
        #expect(ResponseSignature.pathAndQuery(of: URL(string: "https://api.monaryo.com/sdk/v1/subscribers/%24anon%3A3f1c?x=1#frag")!)
            == "/sdk/v1/subscribers/%24anon%3A3f1c?x=1")
        #expect(ResponseSignature.pathAndQuery(of: URL(string: "https://ornek.com/api/sdk/v1/events")!) == "/api/sdk/v1/events")
        #expect(ResponseSignature.sha256Hex(Data()) == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
    }

    @Test("Nonce en az 16 rastgele bayt, standart base64 ve her çağrıda farklı")
    func nonceFormat() {
        let first = ResponseSignature.makeNonce()
        let second = ResponseSignature.makeNonce()
        #expect(first != second)
        #expect(Data(base64Encoded: first)?.count == 16)
        #expect((16...128).contains(first.count))
    }

    // MARK: - Uçtan uca (SDK + sahte sunucu)

    @Test("informational: geçerli imza verified olur ve önbellekte kalıcıdır")
    func informationalVerified() async throws {
        let vectors = try SignatureVectors.load()
        let signer = try TestSigner(seedBase64: vectors.testSeed)
        let clock = TestClock(vectors.date)
        let env = try makeEnvironment(appUserID: "user_42", clock: clock, signingPublicKeys: [vectors.publicKey]) { request in
            signer.respond(to: request, status: 200, body: Fixtures.subscriber(appUserID: "user_42", premiumActive: true), at: clock.now)
        }

        let info = try await env.monaryo.customerInfo()
        #expect(info.verification == .verified)
        let request = try #require(env.transport.requests.first)
        let nonce = try #require(request.headers["X-Monaryo-Nonce"])
        #expect(Data(base64Encoded: nonce)?.count == 16)

        // Önbellekten dönen değer kaydedildiği andaki sonucu taşır.
        let cached = try await env.monaryo.customerInfo()
        #expect(env.transport.requests.count == 1)
        #expect(cached.verification == .verified)
        let entry = try #require(CustomerInfoCache(store: env.keyValueStore).load(for: "user_42"))
        #expect(entry.customerInfo.verification == .verified)
    }

    @Test("informational: imza başlıkları yoksa failed olur ama haklar yine döner")
    func informationalMissingHeaders() async throws {
        let env = try makeEnvironment(appUserID: "user_42") { _ in
            .json(200, Fixtures.subscriber(appUserID: "user_42", premiumActive: true))
        }
        let info = try await env.monaryo.customerInfo()
        #expect(info.verification == .failed)
        #expect(info.isEntitlementActive("premium"))
    }

    @Test("Sunucu gövdesindeki verification alanı SDK sonucunu ezemez")
    func bodyCannotForgeVerification() async throws {
        let env = try makeEnvironment(appUserID: "user_42") { _ in
            .json(200, #"{ "subscriber": { "appUserId": "user_42", "requestedAt": "2026-12-12T09:30:00Z", "verification": "verified" } }"#)
        }
        #expect(try await env.monaryo.customerInfo().verification == .failed)
    }

    @Test("disabled: nonce gönderilmez ve sonuç notRequested")
    func disabledMode() async throws {
        let env = try makeEnvironment(appUserID: "user_42", entitlementVerification: .disabled) { _ in
            .json(200, Fixtures.subscriber(appUserID: "user_42"))
        }
        let info = try await env.monaryo.customerInfo()
        #expect(info.verification == .notRequested)
        #expect(env.transport.requests.first?.headers["X-Monaryo-Nonce"] == nil)
    }

    @Test("enforced: imzasız yanıt signature_verification_failed ile reddedilir, önbellek güncellenmez")
    func enforcedRejects() async throws {
        let env = try makeEnvironment(appUserID: "user_42", entitlementVerification: .enforced) { _ in
            .json(200, Fixtures.subscriber(appUserID: "user_42", premiumActive: true))
        }
        do {
            _ = try await env.monaryo.customerInfo()
            Issue.record("Hata bekleniyordu")
        } catch let error as MonaryoError {
            #expect(error.code == "signature_verification_failed")
            #expect(error == .client(.init(code: .signatureVerificationFailed, message: error.errorDescription ?? "")))
        }
        #expect(CustomerInfoCache(store: env.keyValueStore).load(for: "user_42") == nil)
    }

    @Test("enforced: teklif ve offerings yanıtları da doğrulanır")
    func enforcedOfferings() async throws {
        let env = try makeEnvironment(appUserID: "user_42", entitlementVerification: .enforced) { _ in
            .json(200, Fixtures.offeringsJSON)
        }
        await #expect(throws: MonaryoError.self) { _ = try await env.monaryo.offerings() }
        await #expect(throws: MonaryoError.self) { _ = try await env.monaryo.offers() }
    }

    @Test("enforced: imzasız 503 sunucu hatası olarak kalır ve güvenilir önbelleğe dönülür")
    func enforcedTransientFallsBackToCache() async throws {
        let vectors = try SignatureVectors.load()
        let signer = try TestSigner(seedBase64: vectors.testSeed)
        let clock = TestClock(vectors.date)
        let failing = LockedFlag()
        let env = try makeEnvironment(
            appUserID: "user_42",
            clock: clock,
            entitlementVerification: .enforced,
            signingPublicKeys: [vectors.publicKey]
        ) { request in
            if failing.value { return .json(503, Fixtures.errorBody(status: 503, code: "store_unavailable")) }
            return signer.respond(to: request, status: 200, body: Fixtures.subscriber(appUserID: "user_42", premiumActive: true), at: clock.now)
        }
        #expect(try await env.monaryo.customerInfo().verification == .verified)
        failing.value = true
        let cached = try await env.monaryo.customerInfo(forceRefresh: true)
        #expect(cached.verification == .verified)
        #expect(cached.isEntitlementActive("premium"))
    }

    @Test("enforced: imzasız 429/5xx gövdesi okunmadan sunucu hatası olur", arguments: [429, 500, 502, 503])
    func enforcedTransientIgnoresBody(status: Int) async throws {
        let vectors = try SignatureVectors.load()
        let env = try makeEnvironment(
            appUserID: "user_42", entitlementVerification: .enforced, signingPublicKeys: [vectors.publicKey]
        ) { _ in .json(status, Fixtures.errorBody(status: 404, code: "offer_not_found")) }
        let error = await #expect(throws: MonaryoError.self) { try await env.monaryo.offers() }
        guard case .server(let server)? = error else { Issue.record("Sunucu hatası bekleniyordu"); return }
        #expect(server.status == status)
        #expect(server.code == "unexpected_response")
    }

    @Test("enforced: imzasız 2xx ve 429 dışındaki 4xx reddedilir", arguments: [200, 400, 401, 404, 409, 422])
    func enforcedRejectsOtherStatuses(status: Int) async throws {
        let vectors = try SignatureVectors.load()
        let env = try makeEnvironment(
            appUserID: "user_42", entitlementVerification: .enforced, signingPublicKeys: [vectors.publicKey]
        ) { _ in .json(status, Fixtures.errorBody(status: status, code: "x")) }
        let error = await #expect(throws: MonaryoError.self) { try await env.monaryo.offers() }
        #expect(error?.code == "signature_verification_failed")
    }

    @Test("Saat kayması 5 dakikayı aşarsa failed")
    func clockSkew() async throws {
        let vectors = try SignatureVectors.load()
        let signer = try TestSigner(seedBase64: vectors.testSeed)
        let clock = TestClock(vectors.date)
        let env = try makeEnvironment(appUserID: "user_42", clock: clock, signingPublicKeys: [vectors.publicKey]) { request in
            signer.respond(to: request, status: 200, body: Fixtures.subscriber(appUserID: "user_42"), at: clock.now.addingTimeInterval(-301))
        }
        #expect(try await env.monaryo.customerInfo(forceRefresh: true).verification == .failed)

        let nearEnv = try makeEnvironment(appUserID: "user_42", clock: clock, signingPublicKeys: [vectors.publicKey]) { request in
            signer.respond(to: request, status: 200, body: Fixtures.subscriber(appUserID: "user_42"), at: clock.now.addingTimeInterval(299))
        }
        #expect(try await nearEnv.monaryo.customerInfo(forceRefresh: true).verification == .verified)
    }

    @Test("Başka nonce ile imzalanmış (yeniden oynatılan) yanıt failed")
    func replayedNonce() async throws {
        let vectors = try SignatureVectors.load()
        let signer = try TestSigner(seedBase64: vectors.testSeed)
        let clock = TestClock(vectors.date)
        let env = try makeEnvironment(appUserID: "user_42", clock: clock, signingPublicKeys: [vectors.publicKey]) { request in
            signer.respond(to: request, status: 200, body: Fixtures.subscriber(appUserID: "user_42"), at: clock.now, nonceOverride: "YmFza2EtYmlyLW5vbmNlLTAwMDI=")
        }
        #expect(try await env.monaryo.customerInfo().verification == .failed)
    }

    @Test("Temel adreste yol öneki varsa tam istek yolu imzalanır")
    func basePathPrefix() async throws {
        let vectors = try SignatureVectors.load()
        let signer = try TestSigner(seedBase64: vectors.testSeed)
        let clock = TestClock(vectors.date)
        let env = try makeEnvironment(
            appUserID: "user_42",
            clock: clock,
            signingPublicKeys: [vectors.publicKey],
            baseURL: URL(string: "https://ornek.com/monaryo/")!
        ) { request in
            #expect(request.url.path == "/monaryo/sdk/v1/subscribers/user_42")
            return signer.respond(to: request, status: 200, body: Fixtures.subscriber(appUserID: "user_42"), at: clock.now)
        }
        #expect(try await env.monaryo.customerInfo().verification == .verified)
    }

    @Test("Yeniden denemede her istekte yeni nonce gönderilir; imzalı hata yanıtı da doğrulanır")
    func newNoncePerRetry() async throws {
        let vectors = try SignatureVectors.load()
        let signer = try TestSigner(seedBase64: vectors.testSeed)
        let clock = TestClock(vectors.date)
        let attempts = LockedCounter()
        let env = try makeEnvironment(
            appUserID: "user_42",
            clock: clock,
            entitlementVerification: .enforced,
            signingPublicKeys: [vectors.publicKey]
        ) { request in
            if attempts.increment() == 1 {
                return signer.respond(to: request, status: 503, body: Fixtures.errorBody(status: 503, code: "store_unavailable"), at: clock.now)
            }
            return signer.respond(to: request, status: 400, body: Fixtures.errorBody(status: 400, code: "invalid_nonce"), at: clock.now)
        }
        do {
            _ = try await env.monaryo.customerInfo()
            Issue.record("Hata bekleniyordu")
        } catch let error as MonaryoError {
            // İmzalı 400 güvenilir sayılır: sunucu hatası olarak döner.
            #expect(error.knownCode == .invalidNonce)
            #expect(error.status == 400)
        }
        let nonces = env.transport.requests.compactMap { $0.headers["X-Monaryo-Nonce"] }
        #expect(nonces.count == 2)
        #expect(Set(nonces).count == 2)
    }

    // MARK: - Anahtar çözümü

    @Test("Gömülü anahtar yoksa /keys okunur (kimlik doğrulamasız, nonce'suz) ve cihazda saklanır")
    func tofuFetchesKeys() async throws {
        let signer = TestSigner()
        let clock = TestClock()
        let store = InMemoryKeyValueStore()
        let env = try makeEnvironment(appUserID: "user_42", keyValueStore: store, clock: clock) { request in
            if request.url.path == "/sdk/v1/keys" { return signer.keysResponse() }
            return signer.respond(to: request, status: 200, body: Fixtures.subscriber(appUserID: "user_42"), at: clock.now)
        }
        #expect(try await env.monaryo.customerInfo().verification == .verified)
        let keysRequest = try #require(env.transport.requests.first { $0.url.path == "/sdk/v1/keys" })
        #expect(keysRequest.headers["X-Monaryo-Nonce"] == nil)
        #expect(keysRequest.method == "GET")

        // İkinci SDK örneği aynı depoyla /keys'e gitmeden doğrular.
        let second = try makeEnvironment(appUserID: "user_42", keyValueStore: store, clock: clock) { request in
            if request.url.path == "/sdk/v1/keys" { return .json(500, Fixtures.errorBody(status: 500, code: "internal")) }
            return signer.respond(to: request, status: 200, body: Fixtures.subscriber(appUserID: "user_42"), at: clock.now)
        }
        #expect(try await second.monaryo.customerInfo(forceRefresh: true).verification == .verified)
        #expect(second.transport.requests.allSatisfy { $0.url.path != "/sdk/v1/keys" })
    }

    @Test("Anahtar döndürme: bilinmeyen keyId /keys'i yeniden okutur; aynı kimlik dakikada bir okunur")
    func keyRotation() async throws {
        let oldSigner = TestSigner()
        let newSigner = TestSigner()
        let clock = TestClock()
        let current = LockedFlag()
        let env = try makeEnvironment(appUserID: "user_42", clock: clock) { request in
            let signer = current.value ? newSigner : oldSigner
            if request.url.path == "/sdk/v1/keys" {
                return current.value ? newSigner.keysResponse(including: [oldSigner]) : oldSigner.keysResponse()
            }
            return signer.respond(to: request, status: 200, body: Fixtures.subscriber(appUserID: "user_42"), at: clock.now)
        }
        #expect(try await env.monaryo.customerInfo(forceRefresh: true).verification == .verified)
        current.value = true
        #expect(try await env.monaryo.customerInfo(forceRefresh: true).verification == .verified)
        let keyFetches = env.transport.requests.filter { $0.url.path == "/sdk/v1/keys" }.count
        #expect(keyFetches == 2)
    }

    @Test("Bilinmeyen keyId /keys'te de yoksa failed; dakika dolmadan tekrar okunmaz")
    func unknownKeyRateLimited() async throws {
        let signer = TestSigner()
        let other = TestSigner()
        let clock = TestClock()
        let env = try makeEnvironment(appUserID: "user_42", clock: clock) { request in
            if request.url.path == "/sdk/v1/keys" { return other.keysResponse() }
            return signer.respond(to: request, status: 200, body: Fixtures.subscriber(appUserID: "user_42"), at: clock.now)
        }
        #expect(try await env.monaryo.customerInfo(forceRefresh: true).verification == .failed)
        #expect(try await env.monaryo.customerInfo(forceRefresh: true).verification == .failed)
        #expect(env.transport.requests.filter { $0.url.path == "/sdk/v1/keys" }.count == 1)
        clock.advance(by: 61)
        _ = try await env.monaryo.customerInfo(forceRefresh: true)
        #expect(env.transport.requests.filter { $0.url.path == "/sdk/v1/keys" }.count == 2)
    }

    @Test("/keys yanıtındaki kimliği tutmayan ya da Ed25519 olmayan anahtar atılır")
    func invalidKeysDiscarded() throws {
        let signer = TestSigner()
        let other = TestSigner()
        let response = SigningKeysResponse(signatureVersion: "monaryo-sdk-signature-v1", keys: [
            .init(keyId: signer.keyID, algorithm: "Ed25519", publicKey: signer.publicKeyBase64),
            .init(keyId: signer.keyID, algorithm: "Ed25519", publicKey: other.publicKeyBase64),
            .init(keyId: other.keyID, algorithm: "ES256", publicKey: other.publicKeyBase64),
            .init(keyId: "0011223344556677", algorithm: "Ed25519", publicKey: "kisa"),
        ])
        let keys = SigningKeyResolver.validKeys(from: response)
        #expect(keys.count == 1)
        #expect(keys[signer.keyID] != nil)
    }

    @Test("Gömülü anahtar verilirse yalnız o kullanılır; /keys okunmaz")
    func embeddedKeyOnly() async throws {
        let embedded = TestSigner()
        let stranger = TestSigner()
        let clock = TestClock()
        let env = try makeEnvironment(appUserID: "user_42", clock: clock, signingPublicKeys: [embedded.publicKeyBase64]) { request in
            if request.url.path == "/sdk/v1/keys" { return stranger.keysResponse() }
            return stranger.respond(to: request, status: 200, body: Fixtures.subscriber(appUserID: "user_42"), at: clock.now)
        }
        #expect(try await env.monaryo.customerInfo().verification == .failed)
        #expect(env.transport.requests.allSatisfy { $0.url.path != "/sdk/v1/keys" })
    }

    @Test("Geçersiz gömülü anahtar yapılandırmada reddedilir")
    func invalidEmbeddedKey() {
        #expect(throws: MonaryoError.self) {
            _ = try makeEnvironment(signingPublicKeys: ["bm90LWEta2V5"]) { _ in .json(200, "{}") }
        }
    }
}

/// Eşzamanlı erişime güvenli sayaç.
final class LockedCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var storage = 0

    /// Bir artırır ve yeni değeri döndürür.
    func increment() -> Int {
        lock.lock(); defer { lock.unlock() }
        storage += 1
        return storage
    }
}

/// `URLSessionTransport`'un gerçek `URLSession` yolunu sınayan sahte URL protokolü.
final class SignatureStubURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var lastRequest: URLRequest?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lastRequest = request
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: [
                "X-Monaryo-Signature": "c2ln",
                "X-Monaryo-Signature-Key-Id": "65b60673d6ed884b",
                "X-Monaryo-Signature-Timestamp": "1765531800000",
            ]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("{}".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@Suite("URLSessionTransport imza başlıkları", .serialized)
struct URLSessionTransportSignatureTests {
    @Test("Yanıt imza başlıkları büyük/küçük harften bağımsız taşınır; gönderilen yüzde kodlu yol korunur")
    func headersAndPath() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [SignatureStubURLProtocol.self]
        let transport = URLSessionTransport(session: URLSession(configuration: configuration))
        let url = try #require(URL(string: "https://api.monaryo.com/api/sdk/v1/subscribers/%24anon%3A3f1c?x=1"))
        let response = try await transport.send(HTTPRequest(method: "GET", url: url, headers: ["X-Monaryo-Nonce": "bW9uYXJ5by1ub25jZS0wMDAx"]))

        #expect(response.header("X-Monaryo-Signature") == "c2ln")
        #expect(response.header("x-monaryo-signature-key-id") == "65b60673d6ed884b")
        #expect(response.header("X-MONARYO-SIGNATURE-TIMESTAMP") == "1765531800000")
        let sent = try #require(SignatureStubURLProtocol.lastRequest)
        #expect(sent.value(forHTTPHeaderField: "X-Monaryo-Nonce") == "bW9uYXJ5by1ub25jZS0wMDAx")
        #expect(ResponseSignature.pathAndQuery(of: try #require(sent.url)) == "/api/sdk/v1/subscribers/%24anon%3A3f1c?x=1")
    }
}
