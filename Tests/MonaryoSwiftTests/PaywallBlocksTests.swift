import Foundation
import Testing
@testable import MonaryoSwift

extension PaywallStateStore {
    static func inMemory(
        _ store: InMemoryKeyValueStore = InMemoryKeyValueStore(),
        clock: TestClock = TestClock()
    ) -> PaywallStateStore {
        PaywallStateStore(store: store, now: { clock.now })
    }
}

/// `contracts/examples/paywall-v1.blocks.example.json` belgesiyle kurulan teklifler.
private enum BlocksFixtures {
    static let lifetimeProduct = StoreProduct(
        productIdentifier: "com.acme.premium.lifetime",
        localizedTitle: "Premium Ömür Boyu",
        localizedDescription: "Tek ödeme",
        price: Decimal(string: "1499.99")!,
        localizedPriceString: "₺1.499,99",
        currencyCode: "TRY",
        subscriptionPeriod: nil,
        priceLocale: Locale(identifier: "tr_TR")
    )

    static let products = PaywallFixtures.products + [lifetimeProduct]

    static func document(_ edit: (inout [String: Any]) -> Void = { _ in }) throws -> String {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("contracts/examples/paywall-v1.blocks.example.json")
        var root = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        edit(&root)
        return String(decoding: try JSONSerialization.data(withJSONObject: root), as: UTF8.self)
    }

    static func editComponent(_ type: String, in root: inout [String: Any], _ edit: (inout [String: Any]) -> Void) {
        guard var components = root["components"] as? [[String: Any]] else { return }
        for index in components.indices where components[index]["type"] as? String == type { edit(&components[index]) }
        root["components"] = components
    }

    /// `default` (belge ve çıkış teklifi), `standard` (yalnız aylık), `winback` (yalnız yıllık) teklifleri.
    static func response(document: String, exitOffer: String?) -> String {
        let annual = #"{ "identifier": "$annual", "platformProductIds": { "apple": "com.acme.premium.annual" } }"#
        let monthly = #"{ "identifier": "$monthly", "platformProductIds": { "apple": "com.acme.premium.monthly" } }"#
        let lifetime = #"{ "identifier": "$lifetime", "platformProductIds": { "apple": "com.acme.premium.lifetime" } }"#
        let exit = exitOffer.map { #", "exitOffer": \#($0)"# } ?? ""
        return """
        { "currentOfferingId": "default", "offerings": [
          { "identifier": "default", "packages": [\(annual), \(monthly)],
            "paywall": { "id": "main", "version": 4, "experimentId": "5f0c", "variant": "b", "placement": "onboarding",
                         "document": \(document)\(exit) } },
          { "identifier": "standard", "packages": [\(lifetime)] },
          { "identifier": "winback", "packages": [\(annual)] }
        ] }
        """
    }

    static let sessionExit = #"{ "offeringId": "winback", "frequency": { "type": "session" } }"#

    static func environment(
        document: String? = nil,
        exitOffer: String? = nil,
        keyValueStore: InMemoryKeyValueStore = InMemoryKeyValueStore(),
        clock: TestClock = TestClock()
    ) throws -> TestEnvironment {
        let body = response(document: try document ?? self.document(), exitOffer: exitOffer)
        return try makeEnvironment(appUserID: "user_42", keyValueStore: keyValueStore, products: products, clock: clock) { request in
            request.url.path.hasSuffix("/offerings")
                ? .json(200, body)
                : .json(200, Fixtures.subscriber(appUserID: "user_42"))
        }
    }
}

@Suite("Paywall belgesi: geri sayım, video, karusel, sekme, koşul ve değişken")
struct PaywallBlocksDocumentTests {
    private func decode(_ json: String) throws -> PaywallDocument {
        try PaywallDocument.decode(from: Data(json.utf8))
    }

    private func model(
        _ json: String,
        language: String = "tr-TR",
        products: [StoreProduct] = PaywallFixtures.products,
        inputs: PaywallInputs = PaywallInputs()
    ) throws -> PaywallRenderModel {
        try PaywallRenderModel(offering: PaywallFixtures.offering(products: products, document: json), preferredLanguage: language, inputs: inputs)
    }

    /// Görünen `text` bileşenlerinin anahtarları.
    private func visibleTexts(_ model: PaywallRenderModel, packageID: String? = nil) -> [String] {
        model.components.enumerated().compactMap { index, component in
            guard case .text(let key) = component, model.isVisible(at: index, packageID: packageID) else { return nil }
            return key
        }
    }

    @Test("Sözleşme örneği çözülür ve aynı anlamla yeniden yazılır")
    func decodesExample() throws {
        let document = try decode(BlocksFixtures.document())
        #expect(document.components.count == 13)
        #expect(document.variables == ["firstName": "nameDefault", "plan": "nameDefault"])
        #expect(document.countdownComponent == PaywallCountdownComponent(
            schedule: .duration(seconds: 7200, id: "welcome"),
            labelKey: "timerLabel",
            onEnd: .offering(identifier: "standard")
        ))
        guard case .video(let video) = document.components[0] else { Issue.record("video bekleniyordu"); return }
        #expect(video.muted && video.loop && video.fit == .cover)
        guard case .carousel(let carousel) = document.components[3] else { Issue.record("karusel bekleniyordu"); return }
        #expect(carousel.autoAdvanceSeconds == 5)
        #expect(carousel.pages.map(\.url) == [nil, "https://cdn.example.com/paywall/backup.png", nil])
        #expect(document.tabsComponent?.tabs.map(\.id) == ["monthly", "yearly"])
        #expect(document.visibility.map { $0 != nil } == [false, false, false, false, false, false, false, true, true, true, true, false, false])
        #expect(try PaywallDocument.decode(from: JSONEncoder().encode(document)) == document)
    }

    @Test("Bozuk ya da tanınmayan isteğe bağlı bileşen atlanır; paywall çizilir")
    func skipsBrokenComponents() throws {
        let json = try BlocksFixtures.document { root in
            BlocksFixtures.editComponent("video", in: &root) { $0["url"] = "http://cdn.example.com/a.mp4" }
            BlocksFixtures.editComponent("countdown", in: &root) { $0["mode"] = "weekly" }
            BlocksFixtures.editComponent("carousel", in: &root) { $0["type"] = "hologram" }
        }
        let model = try model(json)
        #expect(model.components.count == 10)
        #expect(model.countdownEnded == nil)
    }

    @Test("Çözülemeyen koşul sağlanmamış sayılır")
    func brokenConditionHides() throws {
        for broken in ["evet" as Any, ["conditions": [] as [Any]], ["conditions": [["field": "weather", "operator": "in", "values": ["sunny"]]]]] {
            let json = try BlocksFixtures.document { root in
                BlocksFixtures.editComponent("subtitle", in: &root) { $0["visibleWhen"] = broken }
            }
            let model = try model(json)
            #expect(!model.isVisible(at: 2, packageID: nil))
            #expect(model.isVisible(at: 1, packageID: nil))
        }
    }

    @Test("Sekme paketleri süzer; paketi olmayan sekme kalkar ve tek sekme kalınca anahtar gizlenir")
    func tabs() throws {
        let json = try BlocksFixtures.document()
        let yearly = try model(json)
        #expect(yearly.selectedTab?.id == "yearly")
        #expect(yearly.packageOptions.map(\.id) == ["$annual"])
        let monthly = try model(json, inputs: PaywallInputs(selectedTabID: "monthly"))
        #expect(monthly.packageOptions.map(\.id) == ["$monthly"])
        #expect(monthly.defaultPackageID == "$monthly")

        let single = try model(json, products: [PaywallFixtures.monthlyProduct])
        #expect(single.tabs.isEmpty)
        #expect(single.packageOptions.map(\.id) == ["$monthly"])
        let index = try #require(single.components.firstIndex { if case .tabs = $0 { true } else { false } })
        #expect(!single.isVisible(at: index, packageID: nil))
    }

    @Test("Koşullar deneme, sekme, sayaç, ülke, dil ve değişkene göre değerlendirilir")
    func visibility() throws {
        let json = try BlocksFixtures.document()
        #expect(try visibleTexts(model(json, language: "tr-TR")) == ["trialNote", "yearlyNote", "turkeyNote"])
        // Aylık pakette deneme yok; dil İngilizce, ülke bilinmiyor.
        #expect(try visibleTexts(model(json, language: "en_US", inputs: PaywallInputs(selectedTabID: "monthly"))).isEmpty)
        let inputs = PaywallInputs(countdownEnded: true, variables: ["plan": "PRO"], country: "tr")
        #expect(try visibleTexts(model(json, language: "en-US", inputs: inputs)) == ["trialNote", "turkeyNote", "proNote"])
    }

    @Test("Bilinmeyen değerde in sağlanmaz, not_in sağlanır; tanınmayan işleç sağlanmaz")
    func unknownValues() {
        func holds(_ op: String, _ country: String?) -> Bool {
            PaywallConditionContext(
                trialEligible: false, packageID: "$annual", tabID: nil, language: "pt-BR", country: country, countdownEnded: nil, variable: { _ in nil }
            ).isVisible(PaywallVisibility(conditions: [PaywallCondition(field: "country", operator: op, values: ["TR"])]))
        }
        #expect(!holds("in", nil) && holds("not_in", nil))
        #expect(holds("in", "tr") && !holds("not_in", "TR"))
        #expect(!holds("like", "TR"))
    }

    @Test("Değişken tek geçişte doldurulur; verilmeyince seçilen dilin varsayılanı yazılır")
    func variables() throws {
        let json = try BlocksFixtures.document()
        #expect(try model(json).text("title", packageID: nil) == "Merhaba, Premium'a geç")
        #expect(try model(json, language: "en").text("title", packageID: nil) == "Hello, go Premium")
        let given = PaywallInputs(variables: PaywallVariables.sanitize(["firstName": "{{price}} <b>Ada</b>"]))
        #expect(try model(json, inputs: given).text("title", packageID: nil) == "{{price}} <b>Ada</b>, Premium'a geç")
    }

    @Test("Değişken değerleri düz metne iner; geçersiz ad ve boş değer atlanır")
    func sanitize() {
        let result = PaywallVariables.sanitize([
            "firstName": "  Ada\u{202E}\n\u{0}Lovelace ",
            "long": String(repeating: "ğ", count: 250),
            "Upper": "x",
            "a-b": "x",
            "ad\u{131}": "x",
            "empty": " \n ",
            String(repeating: "a", count: 33): "x",
        ])
        #expect(result == ["firstName": "Ada Lovelace", "long": String(repeating: "ğ", count: 200)])
    }

    @Test("Yer tutucu olmayan süslü parantezler olduğu gibi kalır")
    func unknownPlaceholders() {
        let values = PaywallPlaceholderValues(price: "₺10", period: "ay", pricePerMonth: "", trialDays: "", productName: "Pro")
        #expect(values.apply(to: "{{unknown}} {{{price}}} {{ x", variables: [:]) == "{{unknown}} {₺10} {{ x")
        #expect(values.apply(to: "{{custom.ad}} · {{pricePerMonth}}", variables: ["ad": "Ada"]) == "Ada")
    }
}

@Suite("Paywall geri sayımı ve çıkış teklifi sıklığı")
struct PaywallStateStoreTests {
    private let component = PaywallCountdownComponent(schedule: .duration(seconds: 120, id: "welcome"))

    @Test("Süreli sayaç cihazda saklanır, biter ve saat geri alınsa da yeniden başlamaz")
    func durationPersists() {
        let values = InMemoryKeyValueStore()
        let clock = TestClock()
        #expect(PaywallStateStore.inMemory(values, clock: clock).readCountdown(component, paywallID: "main").remainingSeconds == 120)
        #expect(values.string(forKey: "monaryo.paywall.countdown.main.welcome") == "1800000000000")

        clock.advance(by: 30.5)
        let state = PaywallStateStore.inMemory(values, clock: clock).readCountdown(component, paywallID: "main")
        #expect(state.remainingSeconds == 90)
        #expect(abs(state.nextTick - 0.5) < 0.001)

        // Saat başlangıçtan geriye alınırsa sayaç tam süreden uzun görünmez.
        clock.advance(by: -600)
        #expect(PaywallStateStore.inMemory(values, clock: clock).readCountdown(component, paywallID: "main").remainingSeconds == 120)

        clock.advance(by: 2_000)
        #expect(PaywallStateStore.inMemory(values, clock: clock).readCountdown(component, paywallID: "main").ended)
        clock.advance(by: -2_000)
        #expect(PaywallStateStore.inMemory(values, clock: clock).readCountdown(component, paywallID: "main").ended)
        #expect(!PaywallStateStore.inMemory(values, clock: clock).readCountdown(component, paywallID: "other").ended)
    }

    @Test("Sabit bitişli sayaç cihaza yazılmaz")
    func until() {
        let clock = TestClock()
        let values = InMemoryKeyValueStore()
        let component = PaywallCountdownComponent(schedule: .until(clock.now.addingTimeInterval(90_061)))
        let store = PaywallStateStore.inMemory(values, clock: clock)
        let state = store.readCountdown(component, paywallID: "main")
        #expect(state.formatted(locale: Locale(identifier: "tr")) == "1\u{202F}gün \u{2066}01:01:01\u{2069}")
        #expect(state.formatted(locale: Locale(identifier: "en")) == "1 day \u{2066}01:01:01\u{2069}")
        clock.advance(by: 90_061)
        #expect(store.readCountdown(component, paywallID: "main") == .ended)
    }

    @Test("Çıkış teklifi oturumda bir kez, gün sınırında N günde bir gösterilir")
    func frequency() {
        let values = InMemoryKeyValueStore()
        let clock = TestClock()
        let first = PaywallStateStore.inMemory(values, clock: clock)
        #expect(first.canShowExitOffer(.session, paywallID: "main"))
        first.markExitOfferShown(paywallID: "main")
        #expect(!first.canShowExitOffer(.session, paywallID: "main"))
        #expect(first.canShowExitOffer(.session, paywallID: "other"))

        // Yeni oturum.
        let second = PaywallStateStore.inMemory(values, clock: clock)
        #expect(second.canShowExitOffer(.session, paywallID: "main"))
        #expect(!second.canShowExitOffer(.days(7), paywallID: "main"))
        clock.advance(by: 7 * 86_400)
        #expect(second.canShowExitOffer(.days(7), paywallID: "main"))
    }
}

@MainActor
@Suite("Paywall ekranı: sekme, sayaç bitişi ve çıkış teklifi")
struct PaywallBlocksViewModelTests {
    private func viewModel(
        _ env: TestEnvironment,
        recorder: PaywallActionRecorder,
        store: PaywallStateStore? = nil
    ) async throws -> PaywallViewModel {
        PaywallViewModel(
            offering: try #require(try await env.monaryo.offerings().current),
            preferredLanguage: "tr-TR",
            country: "TR",
            store: store ?? env.monaryo.paywallState,
            actions: recorder.actions
        )
    }

    private func drain(_ viewModel: PaywallViewModel) async {
        for task in viewModel.pendingEventTasks { await task.value }
    }

    @Test("Sekme değişince o sekmenin paketi seçilir ve satın alınır")
    func selectTab() async throws {
        let recorder = PaywallActionRecorder()
        let viewModel = try await viewModel(BlocksFixtures.environment(), recorder: recorder)
        #expect(viewModel.selectedPackageID == "$annual")
        viewModel.selectTab("monthly")
        #expect(viewModel.selectedPackageID == "$monthly")
        _ = await viewModel.purchase()
        #expect(recorder.purchases == ["$monthly"])
    }

    @Test("Süre dolunca paketler, satın alma ve olaylar belgenin gösterdiği teklife geçer")
    func countdownSwitchesOffering() async throws {
        let clock = TestClock()
        let env = try BlocksFixtures.environment(clock: clock)
        let recorder = PaywallActionRecorder()
        let first = try await viewModel(env, recorder: recorder)
        #expect(first.model?.offering.identifier == "default")
        #expect(first.countdown?.state.remainingSeconds == 7200)

        clock.advance(by: 7200)
        // Açık ekran yeniden görününce cihaz saatine göre tazelenir.
        first.handleAppear()
        #expect(first.model?.offering.identifier == "standard")
        #expect(first.selectedPackageID == "$lifetime")
        _ = await first.purchase()
        await drain(first)
        #expect(recorder.drafts.map(\.offeringId) == ["standard", "standard"])
        #expect(recorder.drafts.allSatisfy { $0.paywallId == "main" && $0.experimentId == "5f0c" && !$0.exitOffer })
        let package = try #require(first.selectedOption?.package)
        #expect(package.paywallContext?.paywallId == "main")

        let second = try await viewModel(env, recorder: recorder)
        #expect(second.model?.offering.identifier == "standard")
    }

    @Test("Saniye geçince sayaç kendiliğinden biter ve ekran yenilenir")
    func countdownRuns() async throws {
        let end = Date().addingTimeInterval(0.05)
        let json = try BlocksFixtures.document { root in
            BlocksFixtures.editComponent("countdown", in: &root) { component in
                component = ["type": "countdown", "mode": "until", "endsAt": "2020-01-01T00:00:00Z", "onEnd": "hide"]
            }
        }
        // Belgedeki an saniye çözünürlüklüdür; geçmiş anı gösteren saatle kısa süre kalır.
        let past = try #require(ISO8601DateFormatter().date(from: "2020-01-01T00:00:00Z"))
        let offset = past.timeIntervalSince(end)
        let store = PaywallStateStore(store: InMemoryKeyValueStore(), now: { Date().addingTimeInterval(offset) })
        let viewModel = try await viewModel(BlocksFixtures.environment(document: json), recorder: PaywallActionRecorder(), store: store)
        viewModel.handleAppear()
        for _ in 0..<200 where viewModel.model?.countdownEnded != true { try await Task.sleep(nanoseconds: 10_000_000) }
        #expect(viewModel.model?.countdownEnded == true)
        #expect(viewModel.model?.offering.identifier == "default")
    }

    @Test("Satın almadan kapatınca çıkış teklifi bir kez gösterilir ve olayları işaretlenir")
    func exitOffer() async throws {
        let env = try BlocksFixtures.environment(exitOffer: BlocksFixtures.sessionExit)
        let recorder = PaywallActionRecorder()
        let first = try await viewModel(env, recorder: recorder)
        first.handleAppear()
        first.handleClose()
        #expect(first.presentExitOffer())
        #expect(first.isExitOffer)
        #expect(first.model?.offering.identifier == "winback")
        #expect(first.selectedPackageID == "$annual")
        _ = await first.purchase()
        first.handleClose()
        #expect(!first.presentExitOffer())
        await drain(first)
        #expect(recorder.drafts.map(\.type) == [.impression, .close, .impression, .purchaseStarted])
        #expect(recorder.drafts.map(\.exitOffer) == [false, false, true, true])
        let shown = try #require(recorder.drafts.last)
        #expect(shown.offeringId == "winback" && shown.paywallId == "main" && shown.placement == "onboarding")
        #expect(shown.experimentId == nil && shown.variant == nil)

        let second = try await viewModel(env, recorder: recorder)
        second.handleAppear()
        second.handleClose()
        #expect(!second.presentExitOffer())
    }

    @Test("Satın alan ya da alımını geri yükleyen kullanıcıya çıkış teklifi gösterilmez")
    func exitOfferAfterPurchase() async throws {
        let env = try BlocksFixtures.environment(exitOffer: BlocksFixtures.sessionExit)
        let viewModel = try await viewModel(env, recorder: PaywallActionRecorder())
        viewModel.handleAppear()
        _ = await viewModel.purchase()
        #expect(!viewModel.presentExitOffer())
    }

    @Test("Ayrı paywall'lı çıkış teklifi o belgeyi çizer; çizilemeyen ve tanınmayan teklif gösterilmez")
    func exitOfferPaywalls() async throws {
        func exit(_ document: String, frequency: String = #"{ "type": "days", "days": 3 }"#, offering: String = "winback") -> String {
            #"{ "offeringId": "\#(offering)", "frequency": \#(frequency), "paywall": { "id": "bye", "version": 2, "document": \#(document) } }"#
        }
        let separate = try await BlocksFixtures.environment(exitOffer: exit(PaywallFixtures.exampleDocumentJSON)).monaryo.offerings()
        let offer = try #require(separate.current?.paywall?.exitOffer)
        #expect(offer.frequency == .days(3))
        #expect(offer.offering.paywall?.id == "bye" && offer.offering.paywall?.version == 2)
        #expect(offer.offering.availablePackages.allSatisfy { $0.paywallContext?.paywallId == "bye" })

        let unsupported = try BlocksFixtures.environment(exitOffer: exit(PaywallFixtures.documentJSON(schemaVersion: 2)))
        let viewModel = try await viewModel(unsupported, recorder: PaywallActionRecorder())
        viewModel.handleAppear()
        #expect(!viewModel.presentExitOffer())
        #expect(!viewModel.isExitOffer)

        for broken in [
            exit(PaywallFixtures.exampleDocumentJSON, frequency: #"{ "type": "hourly" }"#),
            exit(PaywallFixtures.exampleDocumentJSON, offering: "yok"),
            #""winback""#,
        ] {
            let offerings = try await BlocksFixtures.environment(exitOffer: broken).monaryo.offerings()
            #expect(offerings.current?.paywall != nil)
            #expect(offerings.current?.paywall?.exitOffer == nil)
        }
    }

    @Test("Çıkış teklifi alanı kuyrukta yalnız o ekranın olaylarında bulunur")
    func exitOfferPayload() async throws {
        let env = try BlocksFixtures.environment(exitOffer: BlocksFixtures.sessionExit)
        let offering = try #require(try await env.monaryo.offerings().current)
        let paywall = try #require(offering.paywall)
        await env.monaryo.enqueuePaywallEvent(PaywallEventDraft(type: .impression, offering: offering, paywall: paywall))
        await env.monaryo.enqueuePaywallEvent(PaywallEventDraft(type: .impression, offering: offering, paywall: paywall, exitOffer: true))
        let data = try #require(env.keyValueStore.data(forKey: PaywallEventQueue.storageKey))
        let events = try #require(try JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        #expect(events.map { $0["exitOffer"] as? Bool } == [nil, true])
        #expect(events[0].keys.contains("exitOffer") == false)
    }

    @Test("setPaywallVariables değerleri paywall'a geçer ve logOut ile silinir")
    func variables() async throws {
        let env = try BlocksFixtures.environment()
        env.monaryo.setPaywallVariables(["firstName": "Ada\n"])
        let shown = try await viewModel(env, recorder: PaywallActionRecorder())
        #expect(shown.model?.text("title", packageID: nil) == "Ada, Premium'a geç")
        _ = try await env.monaryo.logOut()
        #expect(env.monaryo.paywallState.variables.isEmpty)
    }
}
