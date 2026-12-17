import Foundation
import Testing
@testable import MonaryoSwift

@Suite("Önbellek ve çevrimdışı dönüş")
struct CacheTests {
    @Test("5 dakikadan taze önbellek ağa çıkmadan döner")
    func freshCacheSkipsNetwork() async throws {
        let env = try makeEnvironment(appUserID: "user_42") { _ in .json(200, Fixtures.subscriber(appUserID: "user_42")) }
        _ = try await env.monaryo.customerInfo()
        env.clock.advance(by: 299)
        _ = try await env.monaryo.customerInfo()
        #expect(env.transport.requests.count == 1)
    }

    @Test("Süresi dolan önbellek yenilenir")
    func staleCacheRefetches() async throws {
        let env = try makeEnvironment(appUserID: "user_42") { _ in .json(200, Fixtures.subscriber(appUserID: "user_42")) }
        _ = try await env.monaryo.customerInfo()
        env.clock.advance(by: 301)
        _ = try await env.monaryo.customerInfo()
        #expect(env.transport.requests.count == 2)
    }

    @Test("forceRefresh önbelleği atlar")
    func forceRefresh() async throws {
        let env = try makeEnvironment(appUserID: "user_42") { _ in .json(200, Fixtures.subscriber(appUserID: "user_42")) }
        _ = try await env.monaryo.customerInfo()
        _ = try await env.monaryo.customerInfo(forceRefresh: true)
        #expect(env.transport.requests.count == 2)
    }

    @Test("Ağ yoksa (önbellek eski olsa da) önbellekteki değer döner")
    func offlineFallback() async throws {
        let env = try makeEnvironment(appUserID: "user_42") { _ in
            .json(200, Fixtures.subscriber(appUserID: "user_42", premiumActive: true))
        }
        let online = try await env.monaryo.customerInfo()
        env.clock.advance(by: 3600)
        env.transport.setHandler { _ in throw URLError(.notConnectedToInternet) }

        let offline = try await env.monaryo.customerInfo()
        #expect(offline == online)
        #expect(offline.isEntitlementActive("premium"))
    }

    @Test("Üç günden eski önbellekte süresi dolmuş hak etkin sayılmaz")
    func expiredEntitlementClosesOffline() async throws {
        let env = try makeEnvironment(appUserID: "user_42") { _ in
            .json(200, Fixtures.subscriber(appUserID: "user_42", premiumActive: true))
        }
        let expiry = try #require(try await env.monaryo.customerInfo().entitlements["premium"]?.expiresAt)
        env.transport.setHandler { _ in throw URLError(.notConnectedToInternet) }
        // Hak hâlâ geçerliyken kaydın yaşı önemsizdir.
        env.clock.advance(by: expiry.timeIntervalSince(env.clock.now) - 1)
        #expect(try await env.monaryo.customerInfo().isEntitlementActive("premium"))
        env.clock.advance(by: 2)
        #expect(try await !env.monaryo.customerInfo().isEntitlementActive("premium"))
        #expect(await env.monaryo.cachedCustomerInfo?.isEntitlementActive("premium") == false)
    }

    @Test("Sunucu geçici olarak erişilemezse önbellek döner")
    func serverOutageFallback() async throws {
        let env = try makeEnvironment(appUserID: "user_42") { _ in .json(200, Fixtures.subscriber(appUserID: "user_42")) }
        _ = try await env.monaryo.customerInfo()
        env.transport.setHandler { _ in .json(503, Fixtures.errorBody(status: 503, code: "x")) }
        let info = try await env.monaryo.customerInfo(forceRefresh: true)
        #expect(info.appUserID == "user_42")
    }

    @Test("Önbellek yoksa ağ hatası fırlatılır")
    func offlineWithoutCacheThrows() async throws {
        let env = try makeEnvironment(appUserID: "user_42") { _ in throw URLError(.notConnectedToInternet) }
        do {
            _ = try await env.monaryo.customerInfo()
            Issue.record("Hata bekleniyordu")
        } catch let error as MonaryoError {
            #expect(error == .network(URLError(.notConnectedToInternet)))
        }
    }

    @Test("Kimlik doğrulama hatasında önbelleğe dönülmez")
    func authErrorDoesNotFallback() async throws {
        let env = try makeEnvironment(appUserID: "user_42") { _ in .json(200, Fixtures.subscriber(appUserID: "user_42")) }
        _ = try await env.monaryo.customerInfo()
        env.transport.setHandler { _ in .json(401, Fixtures.errorBody(status: 401, code: "invalid_api_key")) }
        await #expect(throws: MonaryoError.self) { _ = try await env.monaryo.customerInfo(forceRefresh: true) }
    }

    @Test("Önbellek yeni örnekte de (kalıcı depo) kullanılır")
    func cachePersistsAcrossInstances() async throws {
        let storage = InMemoryKeyValueStore()
        let first = try makeEnvironment(appUserID: "user_42", keyValueStore: storage) { _ in
            .json(200, Fixtures.subscriber(appUserID: "user_42"))
        }
        _ = try await first.monaryo.customerInfo()

        let second = try makeEnvironment(appUserID: "user_42", keyValueStore: storage) { _ in throw URLError(.timedOut) }
        let info = try await second.monaryo.customerInfo(forceRefresh: true)
        #expect(info.appUserID == "user_42")
    }

    @Test("Başka kullanıcının önbelleği kullanılmaz")
    func cacheIsPerUser() async throws {
        let storage = InMemoryKeyValueStore()
        let first = try makeEnvironment(appUserID: "user_a", keyValueStore: storage) { _ in
            .json(200, Fixtures.subscriber(appUserID: "user_a"))
        }
        _ = try await first.monaryo.customerInfo()
        let second = try makeEnvironment(appUserID: "user_b", keyValueStore: storage) { _ in throw URLError(.timedOut) }
        await #expect(throws: MonaryoError.self) { _ = try await second.monaryo.customerInfo() }
    }

    @Test("customerInfoStream yalnız içerik değişince değer üretir")
    func streamEmitsOnChange() async throws {
        let premium = LockedFlag()
        let env = try makeEnvironment(appUserID: "user_42") { _ in
            .json(200, Fixtures.subscriber(appUserID: "user_42", premiumActive: premium.value,
                                           requestedAt: premium.value ? "2026-12-12T10:00:00Z" : "2026-12-12T09:00:00Z"))
        }
        var iterator = env.monaryo.customerInfoStream.makeAsyncIterator()

        _ = try await env.monaryo.customerInfo()
        let first = await iterator.next()
        #expect(first?.isEntitlementActive("premium") == false)

        // Aynı içerik: yeni değer üretilmemeli; ardından değişen içerik gelmeli.
        _ = try await env.monaryo.customerInfo(forceRefresh: true)
        premium.value = true
        _ = try await env.monaryo.customerInfo(forceRefresh: true)
        let second = await iterator.next()
        #expect(second?.isEntitlementActive("premium") == true)
    }
}

final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = false
    var value: Bool {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}

@Suite("Anonim kimlik, logIn ve logOut")
struct IdentityTests {
    @Test("İlk açılışta $anon:<uuid> üretilir ve kalıcı saklanır")
    func anonymousIDIsGeneratedAndPersisted() async throws {
        let storage = InMemoryKeyValueStore()
        let first = try makeEnvironment(keyValueStore: storage) { _ in .json(200, "{}") }
        let id = await first.monaryo.appUserID
        #expect(id.hasPrefix("$anon:"))
        #expect(UUID(uuidString: String(id.dropFirst(6))) != nil)
        #expect(id == id.lowercased())
        #expect(await first.monaryo.isAnonymous)
        #expect(storage.string(forKey: IdentityStore.storageKey) == id)

        let second = try makeEnvironment(keyValueStore: storage) { _ in .json(200, "{}") }
        #expect(await second.monaryo.appUserID == id)
    }

    @Test("configure'a verilen appUserID kullanılır")
    func explicitAppUserID() async throws {
        let env = try makeEnvironment(appUserID: "user_42") { _ in .json(200, "{}") }
        #expect(await env.monaryo.appUserID == "user_42")
        #expect(await env.monaryo.isAnonymous == false)
    }

    @Test("logIn anonim kimliği /identify ile bağlar")
    func logInIdentifies() async throws {
        let storage = InMemoryKeyValueStore()
        let env = try makeEnvironment(keyValueStore: storage) { request in
            .json(200, Fixtures.subscriber(appUserID: "user_42", premiumActive: true, extra: #", "created": true"#))
        }
        let anonymousID = await env.monaryo.appUserID

        let result = try await env.monaryo.logIn("user_42")
        #expect(result.created)
        #expect(result.customerInfo.appUserID == "user_42")

        let request = try #require(env.transport.requests.first)
        #expect(request.method == "POST")
        #expect(request.url.path == "/sdk/v1/subscribers/\(anonymousID)/identify")
        #expect(request.url.absoluteString.contains("%24anon%3A"))
        #expect(jsonObject(request.body)["newAppUserId"] as? String == "user_42")
        #expect(request.headers["Content-Type"] == "application/json")

        #expect(await env.monaryo.appUserID == "user_42")
        #expect(storage.string(forKey: IdentityStore.storageKey) == "user_42")

        // Yanıt önbelleğe alındı: sonraki çağrı ağa çıkmaz.
        let cached = try await env.monaryo.customerInfo()
        #expect(cached.isEntitlementActive("premium"))
        #expect(env.transport.requests.count == 1)
    }

    @Test("Aynı kimlikle logIn /identify çağırmaz")
    func logInSameID() async throws {
        let env = try makeEnvironment(appUserID: "user_42") { _ in .json(200, Fixtures.subscriber(appUserID: "user_42")) }
        let result = try await env.monaryo.logIn("user_42")
        #expect(!result.created)
        #expect(env.transport.requests.count == 1)
        #expect(env.transport.requests[0].method == "GET")
    }

    @Test("Geçersiz ya da anonim kimlikle logIn reddedilir")
    func logInRejectsInvalid() async throws {
        let env = try makeEnvironment(appUserID: "user_42") { _ in .json(200, "{}") }
        await #expect(throws: MonaryoError.self) { _ = try await env.monaryo.logIn("geçersiz kimlik") }
        await #expect(throws: MonaryoError.self) { _ = try await env.monaryo.logIn(IdentityStore.makeAnonymousID()) }
        #expect(env.transport.requests.isEmpty)
    }

    @Test("logIn başarısız olursa kimlik değişmez")
    func logInFailureKeepsIdentity() async throws {
        let env = try makeEnvironment(appUserID: "user_a") { _ in .json(422, Fixtures.validationErrorJSON) }
        await #expect(throws: MonaryoError.self) { _ = try await env.monaryo.logIn("user_b") }
        #expect(await env.monaryo.appUserID == "user_a")
    }

    @Test("logOut yeni anonim kimlik üretir, önbelleği temizler")
    func logOutCreatesNewAnonymousID() async throws {
        let storage = InMemoryKeyValueStore()
        let env = try makeEnvironment(appUserID: "user_42", keyValueStore: storage) { request in
            if request.url.path.hasSuffix("user_42") {
                return .json(200, Fixtures.subscriber(appUserID: "user_42", premiumActive: true))
            }
            return .json(200, Fixtures.subscriber(appUserID: "anon"))
        }
        _ = try await env.monaryo.customerInfo()

        let info = try await env.monaryo.logOut()
        let newID = await env.monaryo.appUserID
        #expect(newID.hasPrefix("$anon:"))
        #expect(storage.string(forKey: IdentityStore.storageKey) == newID)
        #expect(!info.isEntitlementActive("premium"))
        #expect(CustomerInfoCache(store: storage).load(for: "user_42") == nil)

        let last = try #require(env.transport.requests.last)
        #expect(last.url.absoluteString.hasSuffix(APIClient.encodePathSegment(newID)))

        _ = try await env.monaryo.logOut()
        #expect(await env.monaryo.appUserID != newID)
    }
}
