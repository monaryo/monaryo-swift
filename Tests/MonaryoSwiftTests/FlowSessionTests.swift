import Foundation
import Testing
@testable import MonaryoSwift

@Suite("Akış oturumu: dallanma, yanıtlar ve olaylar")
struct FlowSessionTests {
    private typealias F = FlowFixtures

    /// Oturumu ve o ana kadar ürettiği olayları birlikte tutar.
    private struct Run {
        var session: FlowSession
        var events: [FlowEventDraft] = []

        init(_ flow: MonaryoFlow) {
            session = FlowSession(flow: flow)
            session.start()
            collect()
        }

        mutating func collect() {
            events += session.drainEvents()
        }

        @discardableResult
        mutating func perform(_ action: FlowAction) -> FlowSession.Effect {
            defer { collect() }
            return session.perform(action)
        }

        @discardableResult
        mutating func select(_ optionID: String, in questionID: String) -> FlowSession.Effect {
            defer { collect() }
            return session.select(optionID, in: questionID)
        }

        mutating func skip() { session.skip(); collect() }
        mutating func back() { perform(.back) }
        mutating func resume() { session.resume(); collect() }
        mutating func close() { session.close(); collect() }
        mutating func systemBack() { session.systemBack(); collect() }

        var types: [String] { events.map(\.type.rawValue) }
        var answers: [[String]] {
            events.filter { $0.type == .answer }.map { [$0.questionId ?? ""] + ($0.optionIds ?? []) }
        }
    }

    private func isUUIDv4(_ value: String) -> Bool {
        guard let uuid = UUID(uuidString: value), uuid.uuidString.lowercased() == value else { return false }
        let characters = Array(value)
        return characters[14] == "4" && "89ab".contains(characters[19])
    }

    @Test("Olaylar oturum kimliği ve 0'dan başlayan sırayla üretilir; son ekranda next tamamlar")
    func emitsOrderedEvents() throws {
        var run = Run(try F.flow())
        run.session.start()
        run.perform(.next)
        run.select("work", in: "goal")
        run.select("habits", in: "topics")
        run.select("notes", in: "topics")
        run.perform(.next)
        run.skip()
        run.perform(.complete)

        #expect(run.types == [
            "flow_viewed", "flow_screen_viewed", "flow_screen_viewed", "flow_answer", "flow_screen_viewed", "flow_answer",
            "flow_screen_viewed", "flow_screen_viewed", "flow_completed",
        ])
        #expect(run.events.map(\.sequence) == Array(0...8))
        #expect(isUUIDv4(run.session.sessionID))
        #expect(run.events.allSatisfy { $0.sessionId == run.session.sessionID && $0.flowId == "onboarding" && $0.flowVersion == 3 })
        #expect(run.events[0].screenId == nil)
        #expect(run.events.dropFirst().map(\.screenId) == ["welcome", "goal", "goal", "topics", "topics", "notifications", "offer", "offer"])
        // Çoklu seçim yanıtı dokunma sırasıyla değil belge sırasıyla bildirilir.
        #expect(run.answers == [["goal", "work"], ["topics", "notes", "habits"]])
        #expect(run.session.result == FlowResult(
            status: .completed,
            answers: ["goal": ["work"], "topics": ["notes", "habits"]],
            lastScreenID: "offer"
        ))

        var last = Run(try F.flow(screens: [F.screen("only", [F.button(F.next)])]))
        last.perform(.next)
        #expect(last.session.result?.status == .completed)
        #expect(last.session.result?.lastScreenID == "only")
    }

    @Test("Seçenek eylemi goTo ile dallanır; atlanan ekran görülmez ve yanıtı bulunmaz")
    func branches() throws {
        var run = Run(try F.flow())
        run.perform(.next)
        run.select("home", in: "goal")
        #expect(run.session.screen.id == "notifications")
        #expect(run.session.canGoBack)
        run.back()
        #expect(run.session.screen.id == "goal")
        #expect(run.session.isSelected("home", in: "goal"))
        run.select("learn", in: "goal")
        #expect(run.session.screen.id == "topics")
        // Değişen yanıt yeniden bildirilir.
        #expect(run.answers == [["goal", "home"], ["goal", "learn"]])
        run.skip()
        run.skip()
        run.perform(.complete)
        #expect(run.session.result?.answers == ["goal": ["learn"]])
        #expect(!run.events.contains { $0.type == .answer && $0.questionId == "topics" })
    }

    @Test("Zorunlu soru yanıtlanmadan ilerletmez; close ve openUrl etkindir")
    func enforcesRequiredQuestions() throws {
        var run = Run(try F.flow(screens: [
            F.screen("one", [F.choice("multiChoice", "q"), F.button(F.next)]),
            F.screen("two", [F.button(F.next)]),
        ]))
        let url = try #require(URL(string: "https://a.b"))
        for action in [FlowAction.next, .complete, .goTo(screenID: "two"), .requestNotifications(then: .stay), .showPaywall(placement: "p", then: .next)] {
            #expect(!run.session.canPerform(action))
            #expect(run.perform(action) == .none)
        }
        #expect(run.session.screen.id == "one")
        #expect(run.session.pendingAction == nil)
        #expect(run.session.canPerform(.close))
        #expect(run.session.canPerform(.openURL(url)))
        #expect(run.perform(.openURL(url)) == .openURL(url))
        #expect(!run.session.canPerform(.back))

        run.select("a", in: "q")
        run.select("a", in: "q")
        #expect(!run.session.canPerform(.next), "kaldırılan seçim yanıt sayılmaz")
        #expect(run.select("yok", in: "q") == .none)
        #expect(run.select("a", in: "yok") == .none)
        run.select("b", in: "q")
        run.perform(.next)
        #expect(run.answers == [["q", "b"]])
        #expect(run.session.screen.id == "two")
    }

    @Test("Yanıt yalnız değişince yeniden, temizlenen isteğe bağlı yanıt boş listeyle gönderilir")
    func reportsChangedAnswersOnly() throws {
        var run = Run(try F.flow(screens: [
            F.screen("one", [F.choice("multiChoice", "q", extra: ["required": false]), F.button(F.next)]),
            F.screen("two", [F.button(F.next)]),
        ]))
        run.perform(.next)
        #expect(run.answers.isEmpty, "hiç yanıtlanmayan soru bildirilmez")
        run.back()
        run.select("a", in: "q")
        run.perform(.next)
        run.back()
        run.perform(.next)
        #expect(run.answers == [["q", "a"]])
        run.back()
        run.select("a", in: "q")
        run.perform(.next)
        #expect(run.answers == [["q", "a"], ["q"]])
        #expect(run.events.last { $0.type == .answer }?.optionIds == [])
        run.perform(.next)
        #expect(run.session.result?.status == .completed)
        #expect(run.session.result?.answers == [:])
    }

    @Test("Atlama, geri ve kapatma yanıt göndermez; goTo geçmişe yazılır")
    func skipBackAndCloseSendNoAnswers() throws {
        var run = Run(try F.flow(screens: [
            F.screen("one", skip: ["type": "goTo", "screenId": "three"], [F.choice("singleChoice", "q"), F.button(F.next)]),
            F.screen("two", [F.button(F.next)]),
            F.screen("three", [F.choice("singleChoice", "r"), F.button(F.next)]),
        ]))
        #expect(!run.session.canGoBack)
        run.select("a", in: "q")
        run.skip()
        #expect(run.session.screen.id == "three")
        run.select("b", in: "r")
        run.back()
        #expect(run.session.screen.id == "one")
        #expect(run.session.isSelected("a", in: "q"))
        run.close()
        run.close()
        run.perform(.next)
        run.skip()
        #expect(run.answers.isEmpty)
        #expect(run.types.suffix(2) == ["flow_screen_viewed", "flow_dismissed"])
        #expect(run.session.result == FlowResult(status: .dismissed, answers: [:], lastScreenID: "one"))
    }

    @Test("Paywall ve izin sürerken diğer eylemler yok sayılır; then değeri uygulanır")
    func waitsForPendingAction() throws {
        for (then, expectedScreen) in [(nil, "two"), ("stay", "one"), ("complete", "one")] as [(String?, String)] {
            var action: F.JSON = ["type": "showPaywall", "placement": "p"]
            action["then"] = then
            var run = Run(try F.flow(screens: [
                F.screen("one", skip: F.next, [F.choice("singleChoice", "q"), F.button(action)]),
                F.screen("two", [F.button(F.next)]),
            ]))
            run.select("a", in: "q")
            let button = try #require(run.session.screen.components[1].button)
            #expect(run.perform(button.action) == .paywall(placement: "p"))
            #expect(run.session.pendingAction == button.action)
            let count = run.events.count
            #expect(run.perform(button.action) == .none)
            #expect(run.select("b", in: "q") == .none)
            run.skip()
            run.back()
            run.systemBack()
            #expect(run.events.count == count)
            #expect(run.session.isSelected("a", in: "q"))
            run.resume()
            run.resume()
            #expect(run.session.screen.id == expectedScreen)
            #expect(run.session.result?.status == (then == "complete" ? .completed : nil))
            #expect(run.answers == (then == "stay" ? [] : [["q", "a"]]))
        }

        // Uygulama akışı süren iş varken de kapatabilir; geç gelen sonuç ikinci kez bitirmez.
        var busy = Run(try F.flow(screens: [
            F.screen("one", [F.button(["type": "requestNotifications", "then": "next"])]),
            F.screen("two", [F.button(F.next)]),
        ]))
        #expect(busy.perform(.requestNotifications(then: .next)) == .notifications)
        busy.close()
        busy.resume()
        #expect(busy.types.filter { $0 == "flow_dismissed" }.count == 1)
        #expect(busy.session.result?.lastScreenID == "one")
    }

    @Test("Sistem geri hareketi önce geri döner, sonra izin varsa kapatır, yoksa etkisizdir")
    func systemBackFollowsDocument() throws {
        let screens = [F.screen("one", [F.button(F.next)]), F.screen("two", [F.button(F.next)])]

        var locked = Run(try F.flow(screens: screens, overrides: ["closeButton": false]))
        locked.perform(.next)
        locked.systemBack()
        #expect(locked.session.screen.id == "one")
        locked.systemBack()
        #expect(locked.session.result == nil)

        var closable = Run(try F.flow(screens: screens, overrides: ["closeButton": true, "backButton": false]))
        closable.perform(.next)
        closable.systemBack()
        #expect(closable.session.result == FlowResult(status: .dismissed, answers: [:], lastScreenID: "two"))
    }

    @Test("Başlamamış oturum olay üretmez ve kapatılamaz")
    func ignoresActionsBeforeStart() throws {
        var session = FlowSession(flow: try F.flow())
        #expect(session.perform(.next) == .none)
        session.skip()
        session.close()
        #expect(session.result == nil)
        #expect(session.drainEvents().isEmpty)
    }
}
