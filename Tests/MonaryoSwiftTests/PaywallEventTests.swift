import Foundation
import Testing
@testable import MonaryoSwift

@Suite("Paywall olayları ve çevrimdışı kuyruk")
struct PaywallEventTests {
    private static let acceptedJSON = #"{ "accepted": 1, "duplicates": 0 }"#
    private static let context = DeviceContext(countryCode: "TR", appVersion: "1.4.0", preferredLanguage: "tr-TR")

    private func draft(_ type: PaywallEventType = .impression, packageId: String? = nil) throws -> PaywallEventDraft {
        let offering = try PaywallFixtures.offering()
        let paywall = try #require(offering.paywall)
        return PaywallEventDraft(type: type, offering: offering, paywall: paywall, packageId: packageId)
    }

    private func sentEvents(_ request: HTTPRequest) -> [[String: Any]] {
        (jsonObject(request.body)["events"] as? [[String: Any]]) ?? []
    }

    private func isUUIDv4(_ value: String) -> Bool {
        guard let uuid = UUID(uuidString: value), uuid.uuidString.lowercased() == value else { return false }
        let characters = Array(value)
        return characters[14] == "4" && "89ab".contains(characters[19])
    }

    @Test("Çevrimiçiyken olay sözleşmedeki alanlarla hemen gönderilir")
    func sendsEventOnline() async throws {
        let env = try makeEnvironment(appUserID: "user_42", deviceContext: Self.context) { _ in .json(200, Self.acceptedJSON) }
        await env.monaryo.trackPaywallEvent(try draft(.purchaseStarted, packageId: "$annual"))

        let request = try #require(env.transport.requests.first)
        #expect(request.method == "POST")
        #expect(request.url.absoluteString == "https://api.test.monaryo.com/sdk/v1/events")
        #expect(request.headers["Content-Type"] == "application/json")
        let event = try #require(sentEvents(request).first)
        let id = try #require(event["id"] as? String)
        #expect(isUUIDv4(id))
        #expect(event["type"] as? String == "purchase_started")
        #expect(event["appUserId"] as? String == "user_42")
        #expect(event["occurredAt"] as? String == MonaryoCoding.formatDate(env.clock.now))
        #expect((event["occurredAt"] as? String)?.hasSuffix("Z") == true)
        #expect(event["offeringId"] as? String == "default")
        #expect(event["paywallId"] as? String == "default")
        #expect(event["paywallVersion"] as? Int == 3)
        #expect(event["experimentId"] as? String == "5f0c")
        #expect(event["variant"] as? String == "b")
        #expect(event["packageId"] as? String == "$annual")
        #expect(event["locale"] as? String == "tr-TR")
        #expect(PaywallEventQueue(store: env.keyValueStore).load().isEmpty)
    }

    @Test("Genel trackPaywallEvent paket kimliğini ister ve olayı gönderir")
    func publicTracking() async throws {
        let env = try makeEnvironment(appUserID: "user_42") { _ in .json(200, Self.acceptedJSON) }
        let offering = try PaywallFixtures.offering()
        await #expect(throws: MonaryoError.self) {
            try await env.monaryo.trackPaywallEvent(.purchaseStarted, offering: offering)
        }
        #expect(env.transport.requests.isEmpty)
        try await env.monaryo.trackPaywallEvent(.impression, offering: offering)
        let request = try #require(env.transport.requests.first)
        let event = try #require(sentEvents(request).first)
        #expect(event["type"] as? String == "paywall_impression")
        #expect(event["paywallId"] as? String == "default")
    }

    @Test("cachedCustomerInfo ağa çıkmadan son bilgiyi verir")
    func cachedCustomerInfo() async throws {
        let env = try makeEnvironment(appUserID: "user_42") { _ in .json(200, Fixtures.subscriber(appUserID: "user_42", premiumActive: true)) }
        #expect(await env.monaryo.cachedCustomerInfo == nil)
        let info = try await env.monaryo.customerInfo()
        #expect(await env.monaryo.cachedCustomerInfo?.appUserID == info.appUserID)
        #expect(env.transport.requests.count == 1)
    }

    @Test("İsteğe bağlı alanlar boşsa gönderilmez")
    func omitsMissingOptionalFields() async throws {
        let env = try makeEnvironment(appUserID: "user_42") { _ in .json(200, Self.acceptedJSON) }
        let offering = try PaywallFixtures.offering()
        let source = try #require(offering.paywall)
        let paywall = PaywallInfo(id: "default", version: 1, experimentId: nil, variant: nil, rawDocument: source.rawDocument)
        await env.monaryo.trackPaywallEvent(PaywallEventDraft(type: .impression, offering: offering, paywall: paywall))
        let request = try #require(env.transport.requests.first)
        let event = try #require(sentEvents(request).first)
        #expect(event["experimentId"] == nil)
        #expect(event["variant"] == nil)
        #expect(event["packageId"] == nil)
        #expect(event["locale"] == nil)
    }

    @Test("Çevrimdışında olaylar kuyrukta birikir, ağ gelince aynı id ile gönderilip kuyruk boşalır")
    func queuesOfflineAndFlushes() async throws {
        let env = try makeEnvironment(appUserID: "user_42") { _ in throw URLError(.notConnectedToInternet) }
        await env.monaryo.trackPaywallEvent(try draft(.impression))
        await env.monaryo.trackPaywallEvent(try draft(.close))

        let queue = PaywallEventQueue(store: env.keyValueStore)
        let queued = queue.load()
        #expect(queued.map(\.type) == ["paywall_impression", "paywall_close"])
        #expect(env.transport.requests.count == 2)

        env.transport.setHandler { _ in .json(200, #"{ "accepted": 2, "duplicates": 0 }"#) }
        await env.monaryo.flushPaywallEvents()

        let request = try #require(env.transport.requests.last)
        #expect(sentEvents(request).compactMap { $0["id"] as? String } == queued.map(\.id))
        #expect(queue.load().isEmpty)
    }

    @Test("Sunucu hatasında yeniden denemede aynı id korunur (idempotent)")
    func keepsIDAcrossRetries() async throws {
        let queueResponses = ResponseQueue([
            .success(.json(503, Fixtures.errorBody(status: 503, code: "store_unavailable"))),
            .success(.json(503, Fixtures.errorBody(status: 503, code: "store_unavailable"))),
            .success(.json(503, Fixtures.errorBody(status: 503, code: "store_unavailable"))),
            .success(.json(200, Self.acceptedJSON)),
        ])
        let env = try makeEnvironment(appUserID: "user_42") { _ in try queueResponses.next() }
        await env.monaryo.trackPaywallEvent(try draft())
        // APIClient üç kez denedi; olay kuyrukta kaldı.
        #expect(env.transport.requests.count == 3)
        let queue = PaywallEventQueue(store: env.keyValueStore)
        let id = try #require(queue.load().first?.id)

        await env.monaryo.flushPaywallEvents()
        let ids = env.transport.requests.flatMap { sentEvents($0).compactMap { $0["id"] as? String } }
        #expect(ids == [id, id, id, id])
        #expect(queue.load().isEmpty)
    }

    @Test("429 hız sınırında olay kuyrukta kalır")
    func keepsOnRateLimit() async throws {
        let env = try makeEnvironment(appUserID: "user_42") { _ in
            .json(429, Fixtures.errorBody(status: 429, code: "rate_limited"))
        }
        await env.monaryo.trackPaywallEvent(try draft())
        #expect(PaywallEventQueue(store: env.keyValueStore).load().count == 1)
    }

    @Test("429 dışındaki 4xx kalıcı hata sayılır ve olay düşürülür", arguments: [400, 401, 413, 422])
    func dropsOnPermanentError(status: Int) async throws {
        let env = try makeEnvironment(appUserID: "user_42") { _ in
            .json(status, Fixtures.errorBody(status: status, code: "validation_failed"))
        }
        await env.monaryo.trackPaywallEvent(try draft())
        #expect(env.transport.requests.count == 1)
        #expect(PaywallEventQueue(store: env.keyValueStore).load().isEmpty)
    }

    @Test("Kuyruk en çok 100 olay tutar; dolunca en eskisi düşer")
    func capsQueue() throws {
        let store = InMemoryKeyValueStore()
        let queue = PaywallEventQueue(store: store)
        for index in 0..<105 {
            queue.append(payload(id: "id-\(index)"))
        }
        let events = queue.load()
        #expect(events.count == 100)
        #expect(events.first?.id == "id-5")
        #expect(events.last?.id == "id-104")

        // Aynı kimlik ikinci kez eklenmez.
        queue.append(payload(id: "id-104"))
        #expect(queue.load().count == 100)
    }

    @Test("Kuyruk istek başına en çok 50 olayla gönderilir")
    func flushesInBatches() async throws {
        let store = InMemoryKeyValueStore()
        let queue = PaywallEventQueue(store: store)
        for index in 0..<100 {
            queue.append(payload(id: "id-\(index)"))
        }
        let env = try makeEnvironment(appUserID: "user_42", keyValueStore: store) { _ in .json(200, Self.acceptedJSON) }
        await env.monaryo.flushPaywallEvents()
        await waitUntil { queue.load().isEmpty }

        let batches = env.transport.requests.map { sentEvents($0).count }
        #expect(batches == [50, 50])
        #expect(queue.load().isEmpty)
    }

    @Test("Önceki oturumdan kalan olaylar SDK açılınca gönderilir")
    func flushesPersistedQueueOnLaunch() async throws {
        let store = InMemoryKeyValueStore()
        PaywallEventQueue(store: store).append(payload(id: "kalan-1"))
        let env = try makeEnvironment(appUserID: "user_42", keyValueStore: store) { _ in .json(200, Self.acceptedJSON) }
        await waitUntil { PaywallEventQueue(store: store).load().isEmpty }
        #expect(env.transport.requests.count == 1)
        let request = try #require(env.transport.requests.first)
        #expect(sentEvents(request).first?["id"] as? String == "kalan-1")
    }

    @Test("Kuyruk boşken SDK açılışında olay isteği yapılmaz")
    func noRequestWhenQueueEmpty() async throws {
        let env = try makeEnvironment(appUserID: "user_42") { _ in .json(200, Self.acceptedJSON) }
        await env.monaryo.flushPaywallEvents()
        #expect(env.transport.requests.isEmpty)
    }

    private func payload(id: String) -> PaywallEventPayload {
        PaywallEventPayload(
            id: id,
            type: "paywall_impression",
            appUserId: "user_42",
            occurredAt: "2026-12-12T09:30:00Z",
            offeringId: "default",
            paywallId: "default",
            paywallVersion: 3,
            experimentId: nil,
            variant: nil,
            packageId: nil,
            locale: "tr-TR"
        )
    }
}
