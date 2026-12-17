import Foundation
import Testing
@testable import MonaryoSwift

enum CenterFixtures {
    static let target = CustomerCenterTarget(productID: "com.acme.premium.annual", store: "apple")
    static let session = "6f2c1f0e-6a53-4a51-9a43-0d8f6a3f7a10"

    static let json = #"""
    { "version": 3,
      "cancel": { "survey": true, "title": null, "defaultOfferId": null, "reasons": [
        { "id": "too_expensive", "title": "Bana pahalı geldi", "freeText": false, "offerId": "indirim" },
        { "id": "technical_issues", "title": null, "freeText": true, "offerId": "destek" },
        { "id": "temporary", "title": null, "freeText": false, "offerId": "yeni_tur" },
        { "id": "other", "title": null, "freeText": true, "offerId": null } ] },
      "refund": { "survey": false, "title": null, "reasons": [], "defaultOfferId": "erisim" },
      "offers": [
        { "id": "indirim", "type": "promotional", "title": null, "message": null, "buttonTitle": null,
          "productId": "com.acme.premium.annual", "offerIdentifier": "kal50", "entitlementId": null, "duration": null, "url": null },
        { "id": "destek", "type": "support", "title": null, "message": null, "buttonTitle": null },
        { "id": "erisim", "type": "promotional_access", "entitlementId": "premium", "duration": "weekly" },
        { "id": "yeni_tur", "type": "gelecek_tur", "title": "?" } ],
      "support": { "email": "destek@ornek.com", "url": null },
      "yeniAlan": { "yok": "sayılır" } }
    """#

    static func config(_ json: String = json) throws -> CustomerCenterConfig {
        try MonaryoCoding.makeAPIDecoder().decode(CustomerCenterConfig.self, from: Data(json.utf8))
    }

    static func flow(_ kind: CustomerCenterFlowKind = .cancel, types: Set<String> = CustomerCenterFlowSession.offerTypes) throws -> CustomerCenterFlowSession {
        try #require(CustomerCenterFlowSession(kind: kind, target: target, sessionID: session, config: config(), supportedOfferTypes: types))
    }
}

@Suite("Müşteri merkezi akışı")
struct CustomerCenterFlowSessionTests {
    @Test("Neden → teklif → kabul: olaylar sırayla ve aynı oturumla üretilir")
    func surveyOfferAccept() throws {
        var flow = try CenterFixtures.flow()
        #expect(flow.step == .survey)
        flow.answer(reasonID: "too_expensive", comment: "açıklama alanı kapalı")
        guard case .offer(let offer) = flow.step else { Issue.record("teklif bekleniyordu"); return }
        #expect(offer.id == "indirim")
        flow.accept()
        flow.accept()
        let events = flow.takeEvents()
        #expect(events.map(\.type) == ["cancel_flow_started", "cancel_survey_answered", "cancel_offer_shown", "cancel_offer_accepted"])
        #expect(events.allSatisfy { $0.sessionId == CenterFixtures.session && $0.store == "apple" && $0.productId == "com.acme.premium.annual" })
        #expect(events[1].reasonId == "too_expensive")
        #expect(events[1].comment == nil, "açıklama yalnız izin verilen nedende gönderilir")
        #expect(events[3].offerId == "indirim")
        #expect(flow.takeEvents().isEmpty)
        // Mağaza ekranında vazgeçip devam eden kullanıcı teklifi "geçmiş" sayılmaz.
        flow.skip()
        #expect(flow.takeEvents().map(\.type) == ["cancel_flow_continued"])
        #expect(flow.step == .store)
    }

    @Test("Her adımda mağazaya geçilebilir; gösterilen teklif geçilince bildirilir")
    func skipping() throws {
        var fromSurvey = try CenterFixtures.flow()
        fromSurvey.skip()
        #expect(fromSurvey.takeEvents().map(\.type) == ["cancel_flow_started", "cancel_flow_continued"])
        var fromOffer = try CenterFixtures.flow(.refund)
        guard case .offer = fromOffer.step else { Issue.record("anketsiz akış teklifle başlamalı"); return }
        fromOffer.skip()
        #expect(fromOffer.takeEvents().map(\.type) == ["refund_flow_started", "refund_offer_shown", "refund_offer_declined", "refund_flow_continued"])
    }

    @Test("Açıklama kırpılır ve 500 kod noktasıyla sınırlanır; boşsa gönderilmez")
    func comments() throws {
        var flow = try CenterFixtures.flow()
        flow.answer(reasonID: "other", comment: "  \(String(repeating: "ğ", count: 600)) ")
        let events = flow.takeEvents()
        #expect(events[1].comment?.unicodeScalars.count == 500)
        #expect(flow.step == .store, "teklifsiz neden mağazaya geçer")
        var empty = try CenterFixtures.flow()
        empty.answer(reasonID: "other", comment: " \n ")
        #expect(empty.takeEvents()[1].comment == nil)
    }

    @Test("Tanınmayan ya da bu cihazda uygulanamayan teklif gösterilmeden atlanır; kapalı akış başlamaz")
    func unsupportedOffers() throws {
        var unknown = try CenterFixtures.flow()
        unknown.answer(reasonID: "temporary")
        #expect(unknown.step == .store)
        var observer = try CenterFixtures.flow(types: CustomerCenterActions.supportedOfferTypes(canPurchase: false))
        observer.answer(reasonID: "too_expensive")
        #expect(observer.takeEvents().map(\.type) == ["cancel_flow_started", "cancel_survey_answered", "cancel_flow_continued"])
        let off = try CenterFixtures.config(#"{ "version": 0, "cancel": null, "refund": null, "offers": [], "support": { "email": null, "url": null } }"#)
        #expect(CustomerCenterFlowSession(kind: .cancel, target: CenterFixtures.target, sessionID: CenterFixtures.session, config: off) == nil)
    }

    @Test("Hazır metinler her neden ve teklif türü için iki dilde vardır")
    func builtInStrings() {
        let keys = ["too_expensive", "not_using", "missing_features", "technical_issues", "found_alternative", "temporary", "other"].map { "reason.cancel.\($0)" }
            + ["accidental_purchase", "not_as_expected", "technical_issues", "forgot_to_cancel", "other"].map { "reason.refund.\($0)" }
            + CustomerCenterFlowSession.offerTypes.map { "offer.\($0).title" }
        for key in keys {
            #expect(CustomerCenterStrings.english[key] != nil, "\(key)")
            #expect(CustomerCenterStrings.turkish[key] != nil, "\(key)")
        }
    }
}

@Suite("Müşteri merkezi akışı görünüm modeli")
@MainActor
struct CustomerCenterFlowViewModelTests {
    final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [String] = []
        func add(_ item: String) { lock.lock(); items.append(item); lock.unlock() }
        var all: [String] { lock.lock(); defer { lock.unlock() }; return items }
    }

    private func makeViewModel(
        config: @escaping @Sendable () async throws -> CustomerCenterConfig,
        purchase: Result<Void, MonaryoError> = .success(()),
        timeout: TimeInterval = 3,
        log: Log = Log()
    ) throws -> CustomerCenterViewModel {
        let info = try CustomerCenterFixtures.info()
        var actions = CustomerCenterActions(
            customerInfo: { _ in info },
            restore: { info },
            appUserID: { "user_42" },
            latestTransactionID: { _ in 77 },
            showManageSubscriptions: { log.add("manage"); return true },
            beginRefundRequest: { log.add("refund \($0)"); return true }
        )
        actions.centerConfig = { _, _ in log.add("config"); return try await config() }
        actions.trackCenterEvents = { $0.forEach { log.add($0.type) } }
        actions.purchaseCenterOffer = { log.add("purchase \($0.offerIdentifier ?? "-")"); try purchase.get() }
        actions.claimCenterAccess = { _, offerID, _ in log.add("claim \(offerID)"); return info }
        return CustomerCenterViewModel(
            options: CustomerCenterOptions(),
            preferredLanguage: "tr-TR",
            actions: actions,
            supportsAppStoreManagement: true,
            centerTimeout: timeout
        )
    }

    @Test("İptal eylemi yalnız akış açıkken görünür; kabul edilen teklif satın alınır ve akış kapanır")
    func acceptOffer() async throws {
        let log = Log()
        let config = try CenterFixtures.config()
        let viewModel = try makeViewModel(config: { config }, log: log)
        await viewModel.load()
        #expect(viewModel.model?.actions.map(\.id) == ["manage", "cancel", "restore"])
        #expect(await viewModel.startFlow(.cancel, target: CenterFixtures.target) == nil)
        #expect(log.all == ["config", "cancel_flow_started"], "ekran açılırken okunan ayar yeniden istenmez")
        _ = await viewModel.answerFlow(reasonID: "too_expensive")
        _ = await viewModel.acceptOffer()
        #expect(viewModel.flow == nil)
        #expect(viewModel.message == "Teklif aboneliğinize uygulandı.")
        #expect(log.all.contains("purchase kal50"))
        #expect(!log.all.contains("manage"))
    }

    @Test("Satın almadan vazgeçen kullanıcı teklif adımında kalır ve iptale devam edebilir")
    func cancelledPurchase() async throws {
        let log = Log()
        let config = try CenterFixtures.config()
        let viewModel = try makeViewModel(config: { config }, purchase: .failure(.purchaseCancelled), log: log)
        await viewModel.load()
        _ = await viewModel.startFlow(.cancel, target: CenterFixtures.target)
        _ = await viewModel.answerFlow(reasonID: "too_expensive")
        _ = await viewModel.acceptOffer()
        #expect(viewModel.flow != nil)
        #expect(viewModel.message == nil)
        _ = await viewModel.skipFlow()
        #expect(viewModel.flow == nil)
        #expect(log.all.suffix(3).contains("manage"))
    }

    @Test("Ayar okunamaz ya da gecikirse kullanıcı doğrudan mağazaya gider")
    func failOpen() async throws {
        let log = Log()
        let failing = try makeViewModel(config: { throw MonaryoError.network(URLError(.notConnectedToInternet)) }, log: log)
        await failing.load()
        #expect(failing.model?.actions.map(\.id) == ["manage", "restore"])
        _ = await failing.startFlow(.refund, target: CenterFixtures.target)
        #expect(failing.flow == nil)
        #expect(log.all.last == "refund 77")

        let slowLog = Log()
        let slow = try makeViewModel(config: { try await Task.sleep(nanoseconds: 30_000_000_000); throw CancellationError() }, timeout: 0.05, log: slowLog)
        _ = await slow.startFlow(.refund, target: CenterFixtures.target)
        #expect(slowLog.all == ["config", "refund 77"])
    }

    @Test("Süreli erişim sunucudan istenir; destek teklifi konsoldaki adresi açar")
    func accessAndSupport() async throws {
        let log = Log()
        let config = try CenterFixtures.config()
        let viewModel = try makeViewModel(config: { config }, log: log)
        _ = await viewModel.startFlow(.refund, target: CenterFixtures.target)
        _ = await viewModel.acceptOffer()
        #expect(log.all.contains("claim erisim"))
        #expect(viewModel.message == "Hesabınıza ek süre tanımlandı.")
        _ = await viewModel.startFlow(.cancel, target: CenterFixtures.target)
        _ = await viewModel.answerFlow(reasonID: "technical_issues", comment: "Açılmıyor")
        let url = await viewModel.acceptOffer()
        #expect(url?.absoluteString.hasPrefix("mailto:destek@ornek.com") == true)
    }

    @Test("App Store dışındaki abonelikte mağaza satın alması isteyen teklif gösterilmez")
    func otherStoreSkipsPurchases() async throws {
        let log = Log()
        let config = try CenterFixtures.config()
        let viewModel = try makeViewModel(config: { config }, log: log)
        _ = await viewModel.startFlow(.cancel, target: CustomerCenterTarget(productID: "premium", store: "google"))
        _ = await viewModel.answerFlow(reasonID: "too_expensive")
        #expect(viewModel.flow == nil)
        #expect(!log.all.contains("cancel_offer_shown"))
    }
}
