import Foundation
import Testing
@testable import MonaryoSwift

@Suite("Akış belgesi çözme")
struct FlowDocumentTests {
    private typealias F = FlowFixtures

    private func decodeDocument(_ document: F.JSON) throws -> FlowDocument {
        try JSONDecoder().decode(FlowDocument.self, from: JSONSerialization.data(withJSONObject: document))
    }

    @Test("Sözleşmedeki örnek belge varsayılanlarla çözülür")
    func decodesExample() throws {
        let flow = try F.flow()
        let document = flow.document
        #expect(flow.id == "onboarding")
        #expect(flow.version == 3)
        #expect(document.schemaVersion == 1)
        #expect(document.defaultLocale == "tr")
        #expect(document.progressBar)
        #expect(document.backButton)
        #expect(!document.closeButton)
        #expect(document.theme.cornerRadius == 12)
        #expect(Set(document.strings.keys) == ["tr", "en"])
        #expect(document.screens.map(\.id) == ["welcome", "goal", "topics", "notifications", "offer"])

        let welcome = document.screens[0].components
        #expect(welcome[3] == .button(FlowButton(textKey: "start", action: .next)))
        #expect(welcome[4].button?.style == .link)
        #expect(welcome[4].button?.action == .openURL(try #require(URL(string: "https://monaryo.com/legal/privacy"))))

        let goal = try #require(document.screens[1].questions.first)
        #expect(goal.id == "goal")
        #expect(goal.isRequired)
        #expect(!goal.allowsMultiple)
        #expect(goal.titleKey == nil)
        #expect(goal.options.map(\.id) == ["work", "home", "learn"])
        #expect(goal.options[1].icon == .heart)
        #expect(goal.options[1].action == .goTo(screenID: "notifications"))

        #expect(document.screens[2].skip?.action == .next)
        #expect(document.screens[2].skip?.textKey == nil)
        #expect(document.screens[3].components[0] == .icon(.sparkle))
        #expect(document.screens[3].components[3] == .spacer(size: 16))
        #expect(document.screens[3].components[4].button?.action == .requestNotifications(then: .next))
        #expect(document.screens[4].components[3].button?.action == .showPaywall(placement: "onboarding", then: .complete))
        #expect(document.screens[4].components[4].button?.style == .secondary)
    }

    @Test("Sorunun öznitelik anahtarı okunur; yanıtı özniteliğe sunucu yazar")
    func readsAttributeKey() throws {
        let document = try F.flow().document
        #expect(document.screens[1].questions.first?.attributeKey == "onboarding_goal")
        let topics = try #require(document.screens[2].questions.first)
        #expect(topics.attributeKey == "onboarding_topics")
        #expect(topics.allowsMultiple)
        #expect(topics.titleKey == "topicsQuestion")

        let plain = try F.flow(screens: [F.screen("one", [F.choice("singleChoice", "q"), F.button(F.next)])])
        #expect(plain.document.screens[0].questions.first?.attributeKey == nil)
    }

    @Test("Tanınmayan bileşen, eylem, simge ve alanlar hata vermeden atlanır")
    func skipsUnknownParts() throws {
        let flow = try F.flow(screens: [
            [
                "id": "one",
                "yeni": 1,
                "components": [
                    ["type": "video", "url": "x"],
                    ["type": "icon", "icon": "rocket"],
                    ["type": "title", "textKey": "start", "renk": "x"],
                    ["type": "features", "items": [["icon": "rocket", "titleKey": "start"], ["icon": "check"]]],
                    F.choice("singleChoice", "q", extra: ["options": [
                        ["id": "a", "textKey": "start", "icon": "rocket", "action": ["type": "teleport"]],
                        ["id": "b", "textKey": "start", "action": F.next],
                        ["id": "c", "textKey": "start", "action": ["type": "back"]],
                        ["textKey": "start"],
                    ]]),
                    F.button(["type": "teleport"]),
                    F.button(["type": "goTo", "screenId": "yok"]),
                    F.button(["type": "goTo", "screenId": "one"]),
                    F.button(["type": "openUrl", "url": "http://a.b"]),
                    F.button(["type": "showPaywall"]),
                    42,
                ] as [Any],
            ],
        ])
        let components = flow.document.screens[0].components
        #expect(components.count == 3)
        #expect(components[0] == .title(textKey: "start"))
        guard case .features(let items) = components[1] else { Issue.record("features bekleniyordu"); return }
        #expect(items.count == 1)
        #expect(items[0].icon == nil)
        #expect(items[0].titleKey == "start")
        let question = try #require(components[2].choice)
        #expect(question.options.map(\.id) == ["a", "b", "c"])
        #expect(question.options.map(\.icon) == [nil, nil, nil])
        #expect(question.options.map(\.action) == [nil, .next, nil])
    }

    @Test("Çok seçimli sorunun seçenek eylemi, desteklenmeyen atlama ve bilinmeyen then düşer")
    func normalizesActions() throws {
        let flow = try F.flow(screens: [
            F.screen("one", skip: ["type": "back"], [
                F.choice("multiChoice", "q", extra: ["options": [
                    ["id": "a", "textKey": "start", "action": F.next],
                    ["id": "b", "textKey": "start"],
                ]]),
                F.button(["type": "requestNotifications"]),
                F.button(["type": "showPaywall", "placement": "p", "then": "yeni"]),
                F.button(["type": "showPaywall", "placement": "p", "then": "stay"], textKey: "continue"),
            ]),
            F.screen("two", skip: ["type": "goTo", "screenId": "yok"], [F.button(["type": "goTo", "screenId": "one"])]),
        ])
        let one = flow.document.screens[0]
        #expect(one.skip == nil)
        #expect(one.questions.first?.options.map(\.action) == [nil, nil])
        #expect(one.questions.first?.isRequired == true)
        #expect(one.components.compactMap(\.button?.action) == [
            .requestNotifications(then: .next),
            .showPaywall(placement: "p", then: .next),
            .showPaywall(placement: "p", then: .stay),
        ])
        let two = flow.document.screens[1]
        #expect(two.skip == nil)
        #expect(two.components.first?.button?.action == .goTo(screenID: "one"))
    }

    @Test("Başka şema sürümü ve çizilebilir ekranı olmayan belge çözülemez")
    func rejectsUnusableDocuments() throws {
        for version in [0, 2] {
            #expect(throws: DecodingError.self) { try decodeDocument(try F.document(overrides: ["schemaVersion": version])) }
        }
        #expect(throws: DecodingError.self) { try decodeDocument(try F.document(overrides: ["schemaVersion": "1"])) }
        #expect(throws: DecodingError.self) { try decodeDocument(try F.document(screens: [])) }
        #expect(throws: DecodingError.self) {
            try decodeDocument(try F.document(screens: [F.screen("one", [["type": "video"]])]))
        }
        #expect(throws: DecodingError.self) {
            try decodeDocument(try F.document(overrides: ["strings": ["en": [String: String]()]]))
        }
        var withoutTheme = try F.document()
        withoutTheme["theme"] = nil
        #expect(throws: DecodingError.self) { try decodeDocument(withoutTheme) }
    }
}

@Suite("Akış çizim modeli")
struct FlowRenderModelTests {
    private typealias F = FlowFixtures

    @Test("Sondaki düğmeler altta sabit kalır; odak başlığa gider")
    func splitsFooter() throws {
        let model = FlowRenderModel(document: try F.flow().document, preferredLanguage: "tr-TR")
        #expect(model.screens.count == 5)
        #expect(model.screens[0].footer.map(\.textKey) == ["start", "learnMore"])
        #expect(model.screens[0].body.count == 3)
        #expect(model.screens[0].focusIndex == 1)
        #expect(model.screens[1].footer.isEmpty)
        #expect(model.screens[4].footer.map(\.textKey) == ["offerSee", "offerFree"])
        #expect(model.progress(at: 0) == 0.2)
        #expect(model.progress(at: 4) == 1)
    }

    @Test("İlerleme yolu kalmayan ekrana flow.skip metinli next düğmesi eklenir")
    func addsFallbackButton() throws {
        let fallback = FlowButton(textKey: "flow.skip", action: .next)
        let flow = try F.flow(screens: [
            F.screen("one", [["type": "video"], ["type": "title", "textKey": "start"], F.button(["type": "teleport"])]),
            F.screen("two", [F.button(["type": "back"]), F.button(["type": "showPaywall", "placement": "p", "then": "stay"])]),
            F.screen("three", skip: F.next, [["type": "title", "textKey": "start"]]),
            F.screen("four", [F.button(["type": "requestNotifications"])]),
            F.screen("five", [F.choice("singleChoice", "q", extra: ["options": [
                ["id": "a", "textKey": "start", "action": F.next],
                ["id": "b", "textKey": "start"],
            ]])]),
        ])
        let model = FlowRenderModel(document: flow.document, preferredLanguage: nil)
        #expect(model.screens[0].footer == [fallback])
        #expect(model.screens[1].footer.last == fallback)
        #expect(model.screens[1].footer.count == 3)
        #expect(model.screens[2].footer.isEmpty)
        #expect(model.screens[3].footer.map(\.action) == [.requestNotifications(then: .next)])
        #expect(model.screens[4].footer.isEmpty)
    }

    @Test("Yerel ayar, eksik metin ve yazı yönü paywall kurallarını izler")
    func resolvesStrings() throws {
        var document = try F.document()
        var strings = try #require(document["strings"] as? [String: [String: String]])
        strings["en"]?["start"] = nil
        strings["ar"] = ["start": "ابدأ"]
        document["strings"] = strings
        let flow = try MonaryoCoding.makeAPIDecoder()
            .decode(FlowResponse.self, from: Data(try F.responseJSON(document: document).utf8)).flow

        let english = FlowRenderModel(document: flow.document, preferredLanguage: "en-GB")
        #expect(english.localeTag == "en")
        #expect(!english.isRightToLeft)
        #expect(english.string("start") == strings["tr"]?["start"])
        #expect(english.string("yok") == "")
        #expect(english.skipText(try #require(flow.document.screens[2].skip)) == strings["en"]?["flow.skip"])

        let arabic = FlowRenderModel(document: flow.document, preferredLanguage: "ar-SA")
        #expect(arabic.localeTag == "ar")
        #expect(arabic.isRightToLeft)
        #expect(arabic.string("start") == "ابدأ")
        #expect(FlowRenderModel(document: flow.document, preferredLanguage: "ja").localeTag == "tr")
    }

    @Test("https olmayan görsel çizilmez")
    func dropsInsecureImages() throws {
        let flow = try F.flow(screens: [
            F.screen("one", [
                ["type": "image", "url": "http://x.test/a.png", "aspectRatio": 1],
                ["type": "image", "url": "https://x.test/a.png", "aspectRatio": 1],
                F.button(F.next),
            ]),
        ])
        let model = FlowRenderModel(document: flow.document, preferredLanguage: nil)
        #expect(model.screens[0].body.count == 1)
        guard case .image(let image) = model.screens[0].body[0] else { Issue.record("image bekleniyordu"); return }
        #expect(image.url == "https://x.test/a.png")
        #expect(image.fit == .cover)
    }
}
