import Foundation

/// Konsoldaki iptal ve iade akışı ayarının bu aboneye göre çözülmüş hâli (`GET /sdk/v1/customer-center`, sözleşme 3.14.1).
/// Metin alanı `nil` ise SDK'nın hazır metni gösterilir.
struct CustomerCenterConfig: Decodable, Sendable, Equatable {
    struct Reason: Decodable, Sendable, Equatable, Identifiable {
        let id: String
        var title: String?
        var freeText: Bool?
        var offerId: String?
    }

    struct Flow: Decodable, Sendable, Equatable {
        var survey: Bool?
        var title: String?
        var reasons: [Reason]?
        var defaultOfferId: String?
    }

    struct Offer: Decodable, Sendable, Equatable, Identifiable {
        let id: String
        let type: String
        var title: String?
        var message: String?
        var buttonTitle: String?
        var productId: String?
        var offerIdentifier: String?
        var url: String?
    }

    struct Support: Decodable, Sendable, Equatable {
        var email: String?
        var url: String?
    }

    var cancel: Flow?
    var refund: Flow?
    var offers: [Offer]?
    var support: Support?
}

/// Akışın amacı: abonelik iptali ya da iade isteği.
enum CustomerCenterFlowKind: String, Sendable, Equatable {
    case cancel, refund
}

/// Kullanıcının üzerinde akışı başlattığı satın alım.
struct CustomerCenterTarget: Sendable, Equatable {
    let productID: String
    let store: String
}

/// Müşteri merkezi olayı (sözleşme 3.14.3); kimlik, zaman ve kullanıcı kuyruğa yazılırken eklenir.
struct CustomerCenterEventDraft: Sendable, Equatable {
    let type: String
    let sessionId: String
    let store: String
    let productId: String
    var reasonId: String?
    var comment: String?
    var offerId: String?
}

/// İptal ve iade akışının arayüzden bağımsız durumu. Her adımda `skip()` ile doğrudan mağazaya geçilebilir; engelleyen bir
/// adım yoktur.
struct CustomerCenterFlowSession: Sendable, Equatable {
    static let maxCommentLength = 500
    static let offerTypes: Set<String> = ["promotional", "win_back", "switch_plan", "pause", "support", "message", "promotional_access"]

    enum Step: Sendable, Equatable {
        case survey
        case offer(CustomerCenterConfig.Offer)
        /// Mağazanın ekranı açılmalı.
        case store
    }

    let kind: CustomerCenterFlowKind
    let target: CustomerCenterTarget
    let sessionID: String
    let flow: CustomerCenterConfig.Flow
    private let offers: [CustomerCenterConfig.Offer]
    private(set) var step: Step
    private(set) var reasonID: String?
    private var isAccepted = false
    /// Henüz kuyruğa yazılmamış olaylar; `takeEvents()` ile alınır.
    private var events: [CustomerCenterEventDraft] = []

    /// - Parameter supportedOfferTypes: Bu cihazda uygulanabilen teklif türleri; ötekiler gösterilmeden atlanır.
    /// - Returns: Akış kapalıysa `nil`.
    init?(
        kind: CustomerCenterFlowKind,
        target: CustomerCenterTarget,
        sessionID: String,
        config: CustomerCenterConfig,
        supportedOfferTypes: Set<String> = CustomerCenterFlowSession.offerTypes
    ) {
        guard let flow = kind == .cancel ? config.cancel : config.refund else { return nil }
        self.kind = kind
        self.target = target
        self.sessionID = sessionID
        self.flow = flow
        offers = (config.offers ?? []).filter { offer in
            supportedOfferTypes.contains(offer.type) && Self.isUsable(offer)
        }
        step = .store
        record("flow_started")
        if flow.survey == true, flow.reasons?.isEmpty == false {
            step = .survey
        } else {
            showOffer(flow.defaultOfferId)
        }
    }

    var reasons: [CustomerCenterConfig.Reason] { flow.reasons ?? [] }

    /// Nedeni (ve isteğe bağlı açıklamayı) kaydeder; nedene bağlı teklif varsa gösterir, yoksa mağazaya geçer.
    mutating func answer(reasonID: String, comment: String? = nil) {
        guard step == .survey, let reason = reasons.first(where: { $0.id == reasonID }) else { return }
        self.reasonID = reasonID
        let text = reason.freeText == true ? (comment ?? "").trimmingCharacters(in: .whitespacesAndNewlines) : ""
        // Sunucu sınırı Unicode kod noktasıyla sayılır.
        let limited = String(String.UnicodeScalarView(text.unicodeScalars.prefix(Self.maxCommentLength)))
        record("survey_answered", comment: limited.isEmpty ? nil : limited)
        showOffer(reason.offerId)
    }

    /// Teklifi ya da anketi geçip mağazaya gider.
    mutating func skip() {
        // Kabul edip mağaza ekranında vazgeçen kullanıcı için ikinci bir yanıt yazılmaz.
        if case .offer(let offer) = step, !isAccepted { record("offer_declined", offerID: offer.id) }
        goToStore()
    }

    /// Kullanıcı gösterilen teklifi kullanmak istedi. Satın alma sonucu mağaza işlemiyle sunucuda doğrulanır.
    mutating func accept() {
        guard case .offer(let offer) = step, !isAccepted else { return }
        isAccepted = true
        record("offer_accepted", offerID: offer.id)
    }

    mutating func takeEvents() -> [CustomerCenterEventDraft] {
        defer { events = [] }
        return events
    }

    private mutating func showOffer(_ id: String?) {
        guard let offer = offers.first(where: { $0.id == id }) else { return goToStore() }
        step = .offer(offer)
        record("offer_shown", offerID: offer.id)
    }

    private mutating func goToStore() {
        step = .store
        record("flow_continued")
    }

    private mutating func record(_ name: String, comment: String? = nil, offerID: String? = nil) {
        events.append(CustomerCenterEventDraft(
            type: "\(kind.rawValue)_\(name)",
            sessionId: sessionID,
            store: target.store,
            productId: target.productID,
            reasonId: reasonID,
            comment: comment,
            offerId: offerID
        ))
    }

    /// Uygulamak için gereken alanı eksik teklif gösterilmez.
    private static func isUsable(_ offer: CustomerCenterConfig.Offer) -> Bool {
        switch offer.type {
        case "promotional", "win_back": return offer.productId?.isEmpty == false && offer.offerIdentifier?.isEmpty == false
        case "switch_plan": return offer.productId?.isEmpty == false
        case "pause": return offer.url.flatMap(URL.init(string:))?.scheme == "https"
        case "message": return offer.message?.isEmpty == false
        default: return true
        }
    }
}
