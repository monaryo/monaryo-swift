import Foundation
import Testing
@testable import MonaryoSwift

@Suite("Müşteri merkezi istekleri")
struct CustomerCenterClientTests {
    @Test("Ayar isteği kullanıcıyı, satın alımı, dili ve oturumu taşır")
    func configRequest() async throws {
        let env = try makeEnvironment(appUserID: "user_42") { _ in .json(200, CenterFixtures.json) }
        let config = try await env.monaryo.customerCenter(target: CenterFixtures.target, locale: "de-DE", sessionID: CenterFixtures.session)
        #expect(config.cancel?.reasons?.count == 4)
        #expect(config.offers?.first?.offerIdentifier == "kal50")
        let url = try #require(env.transport.requests.first?.url)
        #expect(url.path == "/sdk/v1/customer-center")
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(Dictionary(uniqueKeysWithValues: query.map { ($0.name, $0.value) }) == [
            "appUserId": "user_42", "store": "apple", "productId": "com.acme.premium.annual", "locale": "de-DE", "sessionId": CenterFixtures.session,
        ])
    }

    @Test("Olaylar kalıcı kuyrukta bekler ve yalnız kendi alanlarıyla gönderilir")
    func events() async throws {
        let env = try makeEnvironment(appUserID: "user_42") { _ in .json(200, #"{ "accepted": 3, "duplicates": 0 }"#) }
        var flow = try CenterFixtures.flow()
        flow.answer(reasonID: "technical_issues", comment: "Açılmıyor")
        await env.monaryo.enqueueCustomerCenterEvents(flow.takeEvents())
        #expect(env.transport.requests.isEmpty)
        #expect(PaywallEventQueue(store: env.keyValueStore).load().count == 3)
        await env.monaryo.flushPaywallEvents()
        let body = try #require(env.transport.requests.first?.body)
        let root = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        let events = try #require(root["events"] as? [[String: Any]])
        #expect(events.map { $0["type"] as? String } == ["cancel_flow_started", "cancel_survey_answered", "cancel_offer_shown"])
        let common: Set<String> = ["id", "type", "appUserId", "occurredAt", "sessionId", "store", "productId"]
        #expect(Set(events[0].keys).subtracting(["locale"]) == common)
        #expect(Set(events[1].keys).subtracting(["locale"]) == common.union(["reasonId", "comment"]))
        #expect(Set(events[2].keys).subtracting(["locale"]) == common.union(["reasonId", "offerId"]))
    }

    @Test("Süreli erişim isteği teklif ve oturumla gider; ardından abone bilgisi yenilenir")
    func claimAccess() async throws {
        let env = try makeEnvironment(appUserID: "user_42") { request in
            request.method == "POST" ? .json(200, #"{ "grant": { "id": "x" } }"#) : .json(200, Fixtures.subscriber(appUserID: "user_42"))
        }
        _ = try await env.monaryo.claimCustomerCenterAccess(target: CenterFixtures.target, offerID: "erisim", sessionID: CenterFixtures.session)
        let request = try #require(env.transport.requests.first)
        #expect(request.url.path == "/sdk/v1/customer-center/promotional-access")
        let data = try #require(request.body)
        let body = try #require(try JSONSerialization.jsonObject(with: data) as? [String: String])
        #expect(body == ["appUserId": "user_42", "sessionId": CenterFixtures.session, "offerId": "erisim", "store": "apple", "productId": "com.acme.premium.annual"])
        #expect(env.transport.requests.count == 2)
    }
}
