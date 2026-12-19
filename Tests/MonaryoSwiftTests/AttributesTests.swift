import Foundation
import Testing
@testable import MonaryoSwift

@Suite("Abone öznitelikleri")
struct AttributesTests {
    private static let resultJSON = #"{ "updated": 2, "deleted": 1, "ignored": [] }"#

    @Test("Doğru yol, başlık ve gövdeyle POST yapar; nil değer JSON null olarak gider")
    func postsPathAndBody() async throws {
        let env = try makeEnvironment(appUserID: "user@x:1") { _ in .json(200, Self.resultJSON) }
        let result = try await env.monaryo.setAttributes([
            "$email": "ayse@example.com",
            "favorite_team": "Fenerbahçe",
            "plan_hint": nil,
        ])
        #expect(result == SetAttributesResult(updated: 2, deleted: 1, ignored: []))

        let request = try #require(env.transport.requests.first)
        #expect(request.method == "POST")
        #expect(request.url.absoluteString == "https://api.test.monaryo.com/sdk/v1/subscribers/user%40x%3A1/attributes")
        #expect(request.headers["Authorization"] == "Bearer mpk_test_123")
        #expect(request.headers["X-Monaryo-SDK"] == "swift/1.4.1")
        #expect(request.headers["X-Monaryo-Platform"] == "macos")
        #expect(request.headers["Content-Type"] == "application/json")
        #expect(request.timeout == 15)

        let attributes = try #require(jsonObject(request.body)["attributes"] as? [String: Any])
        #expect(attributes.count == 3)
        #expect(attributes["$email"] as? String == "ayse@example.com")
        #expect(attributes["favorite_team"] as? String == "Fenerbahçe")
        #expect(attributes["plan_hint"] is NSNull)
    }

    @Test("Anonim kimlik için yüzde-kodlanmış anonim kimliği kullanır")
    func usesAnonymousID() async throws {
        let env = try makeEnvironment { _ in .json(200, Self.resultJSON) }
        try await env.monaryo.setAttributes(["plan_hint": "pro"])
        let request = try #require(env.transport.requests.first)
        #expect(request.url.absoluteString.contains("/sdk/v1/subscribers/%24anon%3A"))
        #expect(request.url.absoluteString.hasSuffix("/attributes"))
    }

    @Test("logIn sonrası yeni kimliğe yazar")
    func usesIdentityAfterLogIn() async throws {
        let env = try makeEnvironment { request in
            if request.url.path.hasSuffix("/identify") {
                return .json(200, Fixtures.subscriber(appUserID: "user_42", extra: #", "created": true"#))
            }
            return .json(200, Self.resultJSON)
        }
        try await env.monaryo.logIn("user_42")
        try await env.monaryo.setEmail("ayse@example.com")
        #expect(env.transport.requests.last?.url.absoluteString == "https://api.test.monaryo.com/sdk/v1/subscribers/user_42/attributes")
    }

    @Test("Yanıttaki ignored listesi çözülür; eksikse boş kabul edilir")
    func decodesIgnored() async throws {
        let env = try makeEnvironment(appUserID: "user_42") { _ in .json(200, #"{ "updated": 1, "deleted": 0, "ignored": ["$ip"] }"#) }
        #expect(try await env.monaryo.setAttributes(["a": "b"]).ignored == ["$ip"])

        let noIgnored = try makeEnvironment(appUserID: "user_42") { _ in .json(200, #"{ "updated": 0, "deleted": 1 }"#) }
        #expect(try await noIgnored.monaryo.setAttributes(["a": nil]) == SetAttributesResult(updated: 0, deleted: 1, ignored: []))
    }

    @Test(
        "$ip, bilinmeyen $ anahtarı ve desen dışı anahtar istek göndermeden reddedilir",
        arguments: ["$ip", "$unknown", "1abc", "has space", "_x", "ğ", String(repeating: "a", count: 41)]
    )
    func rejectsInvalidKeys(key: String) async throws {
        let env = try makeEnvironment(appUserID: "user_42") { _ in .json(200, Self.resultJSON) }
        await #expect(throws: MonaryoError.invalidAttributes(fields: [key: key.hasPrefix("$") ? "unknown_reserved_key" : "invalid_key"])) {
            try await env.monaryo.setAttributes([key: "x"])
        }
        #expect(env.transport.requests.isEmpty)
    }

    @Test("Uzun değer, 50 üstü anahtar ve boş harita reddedilir; sınır değerler kabul edilir")
    func rejectsLimits() async throws {
        let env = try makeEnvironment(appUserID: "user_42") { _ in .json(200, Self.resultJSON) }
        do {
            try await env.monaryo.setAttributes(["note": String(repeating: "x", count: 501)])
            Issue.record("Hata bekleniyordu")
        } catch let error as MonaryoError {
            #expect(error.code == "validation_failed")
            #expect(error.knownCode == .validationFailed)
            #expect(error.fields == ["note": "too_long"])
        }
        var many: [String: String?] = [:]
        for index in 0..<51 { many["k\(index)"] = "v" }
        await #expect(throws: MonaryoError.self) { try await env.monaryo.setAttributes(many) }
        await #expect(throws: MonaryoError.self) { try await env.monaryo.setAttributes([:]) }
        #expect(env.transport.requests.isEmpty)

        var fifty: [String: String?] = [:]
        for index in 0..<50 { fifty["k\(index)"] = String(repeating: "ş", count: 500) }
        try await env.monaryo.setAttributes(fifty)
        #expect(env.transport.requests.count == 1)
    }

    @Test("Kısayollar doğru rezerve anahtara yazar")
    func shortcuts() async throws {
        let env = try makeEnvironment(appUserID: "user_42") { _ in .json(200, Self.resultJSON) }
        try await env.monaryo.setEmail("ayse@example.com")
        try await env.monaryo.setDisplayName("Ayşe")
        try await env.monaryo.setPhoneNumber(nil)
        try await env.monaryo.setPushToken("abc123")
        try await env.monaryo.setPushToken(Data([0x0a, 0xff]))
        try await env.monaryo.setAttConsentStatus(.notDetermined)
        try await env.monaryo.setAdvertisingId("IDFA-1")

        let bodies = env.transport.requests.map { jsonObject($0.body)["attributes"] as? [String: Any] ?? [:] }
        #expect(bodies.count == 7)
        #expect(bodies[0]["$email"] as? String == "ayse@example.com")
        #expect(bodies[1]["$displayName"] as? String == "Ayşe")
        #expect(bodies[2]["$phoneNumber"] is NSNull)
        #expect(bodies[3]["$apnsTokens"] as? String == "abc123")
        #expect(bodies[4]["$apnsTokens"] as? String == "0aff")
        #expect(bodies[5]["$attConsentStatus"] as? String == "notDetermined")
        #expect(bodies[6]["$idfa"] as? String == "IDFA-1")
        #expect(bodies.allSatisfy { $0.count == 1 })
    }

    @Test("Sunucu doğrulama hatası MonaryoError.server olarak döner")
    func serverError() async throws {
        let env = try makeEnvironment(appUserID: "user_42") { _ in .json(422, Fixtures.validationErrorJSON) }
        do {
            try await env.monaryo.setEmail("bozuk")
            Issue.record("Hata bekleniyordu")
        } catch let error as MonaryoError {
            #expect(error.status == 422)
            #expect(error.code == "validation_failed")
        }
    }
}
