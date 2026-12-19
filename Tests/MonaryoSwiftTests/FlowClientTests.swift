import Foundation
import Testing
@testable import MonaryoSwift

@Suite("Akış indirme ve akış olayları")
struct FlowClientTests {
    private typealias F = FlowFixtures
    private static let acceptedJSON = #"{ "accepted": 1, "duplicates": 0 }"#
    private static let context = DeviceContext(countryCode: "TR", appVersion: "1.4.0", preferredLanguage: "tr-TR")

    private func failure(_ body: () async throws -> Void) async throws -> MonaryoError {
        do {
            try await body()
        } catch let error as MonaryoError {
            return error
        }
        Issue.record("hata bekleniyordu")
        throw CancellationError()
    }

    private func sentEvents(_ request: HTTPRequest) -> [[String: Any]] {
        (jsonObject(request.body)["events"] as? [[String: Any]]) ?? []
    }

    private func draft(
        _ type: FlowEventType,
        sequence: Int,
        screenId: String? = nil,
        questionId: String? = nil,
        optionIds: [String]? = nil
    ) -> FlowEventDraft {
        FlowEventDraft(
            type: type,
            flowId: "onboarding",
            flowVersion: 3,
            sessionId: "5a0d2c1e-7b3f-4c1a-8e2d-0c9b8a7f6e5d",
            sequence: sequence,
            screenId: screenId,
            questionId: questionId,
            optionIds: optionIds
        )
    }

    @Test("getFlow yayındaki akışı indirir ve önbelleğe almaz")
    func downloadsFlow() async throws {
        let body = try F.responseJSON(document: try F.document())
        let env = try makeEnvironment(appUserID: "user_42") { _ in .json(200, body) }
        let flow = try await env.monaryo.getFlow("onboarding")
        #expect(flow.id == "onboarding")
        #expect(flow.version == 3)
        #expect(flow.document.screens.count == 5)
        // Ham belge sunucunun gönderdiğiyle aynıdır; çizicinin atladığı alanlar da korunur.
        let sent = try JSONDecoder().decode(JSONValue.self, from: JSONSerialization.data(withJSONObject: try F.document()))
        #expect(flow.rawDocument == sent)
        _ = try await env.monaryo.getFlow("onboarding")
        #expect(env.transport.requests.count == 2)
        let request = try #require(env.transport.requests.first)
        #expect(request.method == "GET")
        #expect(request.url.absoluteString == "https://api.test.monaryo.com/sdk/v1/flows/onboarding")
    }

    @Test("Geçersiz kimlik istek gönderilmeden reddedilir")
    func rejectsInvalidIdentifier() async throws {
        let env = try makeEnvironment(appUserID: "user_42") { _ in .json(200, "{}") }
        for id in ["", "a", "Onboarding", "1flow", "a_b", "a/b", "ö-akış", String(repeating: "a", count: 64)] {
            let error = try await failure { _ = try await env.monaryo.getFlow(id) }
            #expect(error.code == "validation_failed", "\(id)")
            #expect(error.fields == ["flowId": "invalid"])
        }
        #expect(env.transport.requests.isEmpty)
    }

    @Test("Sunucu ve belge hataları taşınır")
    func surfacesErrors() async throws {
        let missing = try makeEnvironment(appUserID: "user_42") { _ in
            .json(404, Fixtures.errorBody(status: 404, code: "flow_not_found"))
        }
        let notFound = try await failure { _ = try await missing.monaryo.getFlow("onboarding") }
        #expect(notFound.code == "flow_not_found")
        #expect(notFound.knownCode == .flowNotFound)
        #expect(notFound.status == 404)

        let newer = try F.responseJSON(document: try F.document(overrides: ["schemaVersion": 2]))
        let unsupported = try makeEnvironment(appUserID: "user_42") { _ in .json(200, newer) }
        #expect(try await failure { _ = try await unsupported.monaryo.getFlow("onboarding") }.code == "decoding_failed")

        let offline = try makeEnvironment(appUserID: "user_42") { _ in throw URLError(.notConnectedToInternet) }
        #expect(try await failure { _ = try await offline.monaryo.getFlow("onboarding") }.code == "network_error")
    }

    @Test("Akış olayları sözleşmedeki alanlarla, paywall alanları olmadan gönderilir")
    func sendsFlowEvents() async throws {
        let env = try makeEnvironment(appUserID: "user_42", deviceContext: Self.context) { _ in
            .json(200, #"{ "accepted": 3, "duplicates": 0 }"#)
        }
        await env.monaryo.enqueueFlowEvents([
            draft(.viewed, sequence: 0),
            draft(.answer, sequence: 3, screenId: "goal", questionId: "goal", optionIds: ["work"]),
            draft(.answer, sequence: 4, screenId: "topics", questionId: "topics", optionIds: []),
        ])
        // Kuyruğa yazmak ağ beklemez.
        #expect(env.transport.requests.isEmpty)
        #expect(PaywallEventQueue(store: env.keyValueStore).load().count == 3)
        await env.monaryo.flushPaywallEvents()

        let request = try #require(env.transport.requests.first)
        #expect(request.method == "POST")
        #expect(request.url.absoluteString == "https://api.test.monaryo.com/sdk/v1/events")
        let events = sentEvents(request)
        #expect(events.count == 3)
        #expect(Set(events[0].keys) == ["id", "type", "appUserId", "occurredAt", "locale", "flowId", "flowVersion", "sessionId", "sequence"])
        #expect(events[0]["type"] as? String == "flow_viewed")
        #expect(events[0]["appUserId"] as? String == "user_42")
        #expect(events[0]["occurredAt"] as? String == MonaryoCoding.formatDate(env.clock.now))
        #expect(events[0]["locale"] as? String == "tr-TR")
        #expect(events[0]["flowId"] as? String == "onboarding")
        #expect(events[0]["flowVersion"] as? Int == 3)
        #expect(events[0]["sessionId"] as? String == "5a0d2c1e-7b3f-4c1a-8e2d-0c9b8a7f6e5d")
        #expect(events[0]["sequence"] as? Int == 0)

        // Soru `attributeKey` tanımlıyorsa yanıtı özniteliğe sunucu bu olaydan yazar; SDK ayrıca öznitelik göndermez.
        #expect(events[1]["type"] as? String == "flow_answer")
        #expect(events[1]["screenId"] as? String == "goal")
        #expect(events[1]["questionId"] as? String == "goal")
        #expect(events[1]["optionIds"] as? [String] == ["work"])
        #expect(events[1]["offeringId"] == nil)
        #expect(events[1]["paywallId"] == nil)
        // Boş liste gönderilir: sunucu özniteliği siler.
        #expect((events[2]["optionIds"] as? [String])?.isEmpty == true)
        #expect(Set(events.compactMap { $0["id"] as? String }).count == 3)
        #expect(env.transport.requests.count == 1)
        #expect(!env.transport.requests.contains { $0.url.path.hasSuffix("/attributes") })
        #expect(PaywallEventQueue(store: env.keyValueStore).load().isEmpty)
    }

    @Test("Çevrimdışıyken akış olayı aynı id ile saklanır ve paywall olaylarıyla birlikte gönderilir")
    func queuesOffline() async throws {
        let env = try makeEnvironment(appUserID: "user_42") { _ in throw URLError(.notConnectedToInternet) }
        await env.monaryo.enqueueFlowEvents([draft(.screenViewed, sequence: 1, screenId: "welcome")])
        await env.monaryo.flushPaywallEvents()
        let offering = try PaywallFixtures.offering()
        try await env.monaryo.trackPaywallEvent(.impression, offering: offering)

        let queue = PaywallEventQueue(store: env.keyValueStore)
        let queued = queue.load()
        #expect(queued.map(\.type) == ["flow_screen_viewed", "paywall_impression"])
        #expect(queued[0].flowId == "onboarding")
        #expect(queued[0].offeringId == nil)
        #expect(queued[1].offeringId == "default")
        #expect(queued[1].flowId == nil)

        env.transport.setHandler { _ in .json(200, #"{ "accepted": 2, "duplicates": 0 }"#) }
        await env.monaryo.flushPaywallEvents()
        let request = try #require(env.transport.requests.last)
        #expect(sentEvents(request).compactMap { $0["id"] as? String } == queued.map(\.id))
        #expect(queue.load().isEmpty)
    }

    @Test("Eski sürümün kuyruğa yazdığı paywall olayı okunur")
    func readsLegacyQueue() throws {
        let legacy = #"""
        [{ "id": "0b7f4d1e-6a3c-4e1b-9d2a-1f0c8e5b7a21", "type": "paywall_impression", "appUserId": "user_42",
           "occurredAt": "2026-12-14T09:30:00Z", "offeringId": "default", "paywallId": "default", "paywallVersion": 3 }]
        """#
        let events = try JSONDecoder().decode([PaywallEventPayload].self, from: Data(legacy.utf8))
        #expect(events.first?.offeringId == "default")
        #expect(events.first?.paywallVersion == 3)
        #expect(events.first?.flowId == nil)
    }
}

/// Akış eylemlerini kaydeden sahte uygulama.
final class FlowActionRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var recordedDrafts: [FlowEventDraft] = []
    private var recordedPlacements: [String] = []
    private var offering: Offering?

    var drafts: [FlowEventDraft] { lock.withLock { recordedDrafts } }
    var types: [String] { drafts.map(\.type.rawValue) }
    var placements: [String] { lock.withLock { recordedPlacements } }

    func setOffering(_ value: Offering?) {
        lock.withLock { offering = value }
    }

    var actions: FlowActions {
        FlowActions(
            loadPaywall: { [self] placement in
                lock.withLock {
                    recordedPlacements.append(placement)
                    return offering
                }
            },
            track: { [self] drafts in
                lock.withLock { recordedDrafts += drafts }
            }
        )
    }
}

/// Geri çağrıların sonucunu toplayan kutu.
final class FlowCallLog<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [Value] = []

    var values: [Value] { lock.withLock { recorded } }

    func append(_ value: Value) {
        lock.withLock { recorded.append(value) }
    }
}

@MainActor
@Suite("Akış görünüm modeli: sonuç, paywall ve bildirim izni")
struct FlowViewModelTests {
    private typealias F = FlowFixtures
    private typealias Ending = Result<FlowResult, MonaryoError>

    private func makeViewModel(
        _ flow: MonaryoFlow,
        recorder: FlowActionRecorder,
        options: FlowOptions = FlowOptions(),
        endings: FlowCallLog<Ending> = FlowCallLog()
    ) -> FlowViewModel {
        FlowViewModel(flow: flow, preferredLanguage: "tr-TR", options: options, actions: recorder.actions) { endings.append($0) }
    }

    /// Bekleyen izin/paywall görevleri ve olay yazımı bitene kadar bekler.
    private func settle(_ viewModel: FlowViewModel) async {
        for _ in 0..<20 { await Task.yield() }
        await viewModel.lastEventTask?.value
    }

    private func permissionFlow(then: String = "next") throws -> MonaryoFlow {
        try F.flow(screens: [
            F.screen("one", [F.button(["type": "requestNotifications", "then": then])]),
            F.screen("two", [F.button(F.next)]),
        ])
    }

    private func paywallFlow(then: String) throws -> MonaryoFlow {
        try F.flow(screens: [
            F.screen("one", [F.choice("singleChoice", "q"), F.button(["type": "showPaywall", "placement": "onboarding", "then": then])]),
            F.screen("two", [F.button(F.next)]),
        ])
    }

    @Test("Görünme olayları bir kez gönderilir; sonuç tam bir kez bildirilir")
    func reportsResultOnce() async throws {
        let recorder = FlowActionRecorder()
        let endings = FlowCallLog<Ending>()
        let viewModel = makeViewModel(try F.flow(), recorder: recorder, endings: endings)
        viewModel.handleAppear { _ in }
        viewModel.handleAppear { _ in }
        await settle(viewModel)
        #expect(recorder.types == ["flow_viewed", "flow_screen_viewed"])

        viewModel.perform(.next)
        let goal = try #require(viewModel.session.screen.questions.first)
        viewModel.select(goal.options[1], in: goal)
        #expect(viewModel.session.screen.id == "notifications")
        #expect(viewModel.screen.footer.map(\.textKey) == ["notifyAllow"])
        viewModel.skip()
        viewModel.perform(.complete)
        viewModel.close()
        viewModel.handleDisappear()
        await settle(viewModel)

        #expect(viewModel.isFinished)
        #expect(endings.values == [.success(FlowResult(status: .completed, answers: ["goal": ["home"]], lastScreenID: "offer"))])
        #expect(recorder.types == [
            "flow_viewed", "flow_screen_viewed", "flow_screen_viewed", "flow_answer", "flow_screen_viewed", "flow_screen_viewed",
            "flow_completed",
        ])
        #expect(recorder.drafts.map(\.sequence) == Array(0...6))
        let answer = try #require(recorder.drafts.first { $0.type == .answer })
        #expect(answer.questionId == "goal")
        #expect(answer.optionIds == ["home"])
    }

    @Test("Kapatma ve uygulamanın görünümü kaldırması dismissed sonucu verir")
    func dismisses() async throws {
        let recorder = FlowActionRecorder()
        let endings = FlowCallLog<Ending>()
        let closed = makeViewModel(try F.flow(), recorder: recorder, endings: endings)
        closed.handleAppear { _ in }
        closed.perform(.next)
        closed.close()
        closed.close()
        await settle(closed)
        #expect(endings.values == [.success(FlowResult(status: .dismissed, answers: [:], lastScreenID: "goal"))])
        #expect(recorder.types.last == "flow_dismissed")
        #expect(recorder.types.filter { $0 == "flow_dismissed" }.count == 1)

        let removedEndings = FlowCallLog<Ending>()
        let removed = makeViewModel(try F.flow(), recorder: FlowActionRecorder(), endings: removedEndings)
        removed.handleAppear { _ in }
        removed.handleDisappear()
        #expect(removedEndings.values == [.success(FlowResult(status: .dismissed, answers: [:], lastScreenID: "welcome"))])
    }

    @Test("Bildirim izni geri çağrıya bırakılır; ret ya da eksik geri çağrı akışı durdurmaz")
    func delegatesNotificationPermission() async throws {
        for granted in [true, false] {
            let calls = FlowCallLog<Bool>()
            let options = FlowOptions(onRequestNotifications: {
                calls.append(granted)
                return granted
            })
            let viewModel = makeViewModel(try permissionFlow(), recorder: FlowActionRecorder(), options: options)
            viewModel.handleAppear { _ in }
            viewModel.perform(.requestNotifications(then: .next))
            // İzin sonucu beklenirken ekran değişmez ve ikinci dokunuş yok sayılır.
            #expect(viewModel.session.screen.id == "one")
            viewModel.perform(.requestNotifications(then: .next))
            await settle(viewModel)
            #expect(calls.values == [granted])
            #expect(viewModel.session.screen.id == "two")
        }

        let missing = makeViewModel(try permissionFlow(), recorder: FlowActionRecorder())
        missing.handleAppear { _ in }
        missing.perform(.requestNotifications(then: .next))
        #expect(missing.session.screen.id == "two")

        let endings = FlowCallLog<Ending>()
        let completing = makeViewModel(try permissionFlow(then: "complete"), recorder: FlowActionRecorder(), endings: endings)
        completing.handleAppear { _ in }
        completing.perform(.requestNotifications(then: .complete))
        #expect(endings.values == [.success(FlowResult(status: .completed, answers: [:], lastScreenID: "one"))])
    }

    @Test("Paywall kapanınca then uygulanır; paywall yoksa akış hemen sürer")
    func continuesAfterPaywall() async throws {
        let recorder = FlowActionRecorder()
        recorder.setOffering(try PaywallFixtures.offering())
        let endings = FlowCallLog<Ending>()
        let viewModel = makeViewModel(try paywallFlow(then: "complete"), recorder: recorder, endings: endings)
        viewModel.handleAppear { _ in }
        let question = try #require(viewModel.session.screen.questions.first)
        viewModel.select(question.options[0], in: question)
        viewModel.perform(.showPaywall(placement: "onboarding", then: .complete))
        await settle(viewModel)
        #expect(recorder.placements == ["onboarding"])
        #expect(viewModel.paywallOffering?.identifier == "default")
        #expect(endings.values.isEmpty)
        // Akışın üzerini örten paywall kapanış sayılmaz.
        viewModel.handleDisappear()
        #expect(!viewModel.isFinished)

        viewModel.paywallOffering = nil
        viewModel.resume()
        viewModel.resume()
        await settle(viewModel)
        #expect(endings.values == [.success(FlowResult(status: .completed, answers: ["q": ["a"]], lastScreenID: "one"))])
        #expect(recorder.types.suffix(2) == ["flow_answer", "flow_completed"])

        let empty = FlowActionRecorder()
        let skipping = makeViewModel(try paywallFlow(then: "next"), recorder: empty)
        skipping.handleAppear { _ in }
        let first = try #require(skipping.session.screen.questions.first)
        skipping.select(first.options[1], in: first)
        skipping.perform(.showPaywall(placement: "onboarding", then: .next))
        await settle(skipping)
        #expect(empty.placements == ["onboarding"])
        #expect(skipping.paywallOffering == nil)
        #expect(skipping.session.screen.id == "two")
    }

    @Test("Bağlantıyı geri çağrı varsa uygulama, yoksa sistem açar; açılan ekran kapanış sayılmaz")
    func opensLinks() async throws {
        let url = try #require(URL(string: "https://monaryo.com/legal/privacy"))
        let system = FlowCallLog<URL>()
        let plain = makeViewModel(try F.flow(), recorder: FlowActionRecorder())
        plain.handleAppear { system.append($0) }
        plain.perform(.openURL(url))
        #expect(system.values == [url])
        #expect(plain.session.screen.id == "welcome")

        let app = FlowCallLog<URL>()
        let ignored = FlowCallLog<URL>()
        let custom = makeViewModel(try F.flow(), recorder: FlowActionRecorder(), options: FlowOptions(onOpenURL: { app.append($0) }))
        custom.handleAppear { ignored.append($0) }
        custom.perform(.openURL(url))
        #expect(app.values == [url])
        #expect(ignored.values.isEmpty)
        custom.handleDisappear()
        #expect(!custom.isFinished)
        custom.handleAppear { ignored.append($0) }
        custom.handleDisappear()
        #expect(custom.isFinished)
    }

    @Test("Hiç gösterilmeden bırakılan akış presentation_unavailable, gösterilip bırakılan dismissed verir")
    func reportsWhenReleased() async throws {
        let unseen = FlowCallLog<Ending>()
        var viewModel: FlowViewModel? = makeViewModel(try F.flow(), recorder: FlowActionRecorder(), endings: unseen)
        viewModel = nil
        await waitUntil { !unseen.values.isEmpty }
        guard case .failure(let error)? = unseen.values.first else { Issue.record("hata bekleniyordu"); return }
        #expect(error.code == "presentation_unavailable")

        let recorder = FlowActionRecorder()
        let seen = FlowCallLog<Ending>()
        viewModel = makeViewModel(try F.flow(), recorder: recorder, endings: seen)
        viewModel?.handleAppear { _ in }
        viewModel = nil
        await waitUntil { !seen.values.isEmpty && recorder.types.last == "flow_dismissed" }
        #expect(seen.values == [.success(FlowResult(status: .dismissed, answers: [:], lastScreenID: "welcome"))])
        #expect(recorder.types == ["flow_viewed", "flow_screen_viewed", "flow_dismissed"])
    }
}
