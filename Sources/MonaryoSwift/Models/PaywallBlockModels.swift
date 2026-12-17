import Foundation

// `contracts/paywall-v1.json` belgesine SDK 1.4.0 ile eklenen bileşenler ve alanlar.

// MARK: - Geri sayım

/// `countdown` bileşeni. Biten sayaç yeniden başlamaz.
public struct PaywallCountdownComponent: Sendable, Codable, Equatable {
    public enum Schedule: Sendable, Equatable {
        /// Herkes için aynı an.
        case until(Date)
        /// Süre bu cihazdaki ilk gösterimde başlar ve `id` ile saklanır.
        case duration(seconds: Int, id: String)
    }

    /// Süre dolunca olacak olan.
    public enum End: Sendable, Equatable {
        /// Sayaç gizlenir.
        case hide
        /// Sayacın yerine metin yazılır.
        case text(key: String)
        /// Sayaç gizlenir ve paketler başka bir teklife geçer (`PaywallInfo.linkedOfferings`).
        case offering(identifier: String)
    }

    public let schedule: Schedule
    public let labelKey: String?
    public let onEnd: End

    public init(schedule: Schedule, labelKey: String? = nil, onEnd: End = .hide) {
        self.schedule = schedule
        self.labelKey = labelKey
        self.onEnd = onEnd
    }

    enum CodingKeys: String, CodingKey {
        case type, mode, endsAt, durationSeconds, id, labelKey, onEnd, endedTextKey, offeringId
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .mode) {
        case "until":
            guard let date = ISO8601DateFormatter().date(from: try c.decode(String.self, forKey: .endsAt)) else {
                throw DecodingError.dataCorruptedError(forKey: .endsAt, in: c, debugDescription: "endsAt geçersiz.")
            }
            schedule = .until(date)
        case "duration":
            let seconds = try c.decode(Int.self, forKey: .durationSeconds)
            let id = try c.decode(String.self, forKey: .id)
            guard (60...2_592_000).contains(seconds), !id.isEmpty else {
                throw DecodingError.dataCorruptedError(forKey: .durationSeconds, in: c, debugDescription: "Süre ya da id geçersiz.")
            }
            schedule = .duration(seconds: seconds, id: id)
        default:
            throw DecodingError.dataCorruptedError(forKey: .mode, in: c, debugDescription: "mode tanınmıyor.")
        }
        labelKey = try c.decodeIfPresent(String.self, forKey: .labelKey)
        switch try c.decode(String.self, forKey: .onEnd) {
        case "hide": onEnd = .hide
        case "text": onEnd = .text(key: try c.decode(String.self, forKey: .endedTextKey))
        case "offering": onEnd = .offering(identifier: try c.decode(String.self, forKey: .offeringId))
        default: throw DecodingError.dataCorruptedError(forKey: .onEnd, in: c, debugDescription: "onEnd tanınmıyor.")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode("countdown", forKey: .type)
        switch schedule {
        case .until(let date):
            try c.encode("until", forKey: .mode)
            try c.encode(ISO8601DateFormatter().string(from: date), forKey: .endsAt)
        case .duration(let seconds, let id):
            try c.encode("duration", forKey: .mode)
            try c.encode(seconds, forKey: .durationSeconds)
            try c.encode(id, forKey: .id)
        }
        try c.encodeIfPresent(labelKey, forKey: .labelKey)
        switch onEnd {
        case .hide:
            try c.encode("hide", forKey: .onEnd)
        case .text(let key):
            try c.encode("text", forKey: .onEnd)
            try c.encode(key, forKey: .endedTextKey)
        case .offering(let identifier):
            try c.encode("offering", forKey: .onEnd)
            try c.encode(identifier, forKey: .offeringId)
        }
    }
}

// MARK: - Video

/// `video` bileşeni.
public struct PaywallVideoComponent: Sendable, Codable, Equatable {
    public let url: String
    /// Video başlamadan ya da oynatılamadığında gösterilen görsel.
    public let posterUrl: String
    /// Genişlik / yükseklik.
    public let aspectRatio: Double
    public let fit: PaywallImageComponent.Fit
    /// Sessiz video kendiliğinden başlar; sesli video kullanıcı başlatınca oynar.
    public let muted: Bool
    public let loop: Bool
    public let altKey: String?

    public init(
        url: String,
        posterUrl: String,
        aspectRatio: Double,
        fit: PaywallImageComponent.Fit = .cover,
        muted: Bool = true,
        loop: Bool = true,
        altKey: String? = nil
    ) {
        self.url = url
        self.posterUrl = posterUrl
        self.aspectRatio = aspectRatio
        self.fit = fit
        self.muted = muted
        self.loop = loop
        self.altKey = altKey
    }

    enum CodingKeys: String, CodingKey {
        case type, url, posterUrl, aspectRatio, fit, muted, loop, altKey
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        url = try c.decodeHTTPS(.url)
        posterUrl = try c.decodeHTTPS(.posterUrl)
        aspectRatio = try c.decode(Double.self, forKey: .aspectRatio)
        fit = try c.decodeIfPresent(PaywallImageComponent.Fit.self, forKey: .fit) ?? .cover
        muted = try c.decodeIfPresent(Bool.self, forKey: .muted) ?? true
        loop = try c.decodeIfPresent(Bool.self, forKey: .loop) ?? true
        altKey = try c.decodeIfPresent(String.self, forKey: .altKey)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode("video", forKey: .type)
        try c.encode(url, forKey: .url)
        try c.encode(posterUrl, forKey: .posterUrl)
        try c.encode(aspectRatio, forKey: .aspectRatio)
        try c.encode(fit, forKey: .fit)
        try c.encode(muted, forKey: .muted)
        try c.encode(loop, forKey: .loop)
        try c.encodeIfPresent(altKey, forKey: .altKey)
    }
}

// MARK: - Karusel

/// `carousel` bileşeni.
public struct PaywallCarouselComponent: Sendable, Codable, Equatable {
    public struct Page: Sendable, Codable, Equatable {
        public let url: String?
        public let altKey: String?
        public let titleKey: String?
        public let textKey: String?

        public init(url: String? = nil, altKey: String? = nil, titleKey: String? = nil, textKey: String? = nil) {
            self.url = url
            self.altKey = altKey
            self.titleKey = titleKey
            self.textKey = textKey
        }

        enum CodingKeys: String, CodingKey {
            case url, altKey, titleKey, textKey
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            url = c.contains(.url) ? try c.decodeHTTPS(.url) : nil
            altKey = try c.decodeIfPresent(String.self, forKey: .altKey)
            titleKey = try c.decodeIfPresent(String.self, forKey: .titleKey)
            textKey = try c.decodeIfPresent(String.self, forKey: .textKey)
        }
    }

    /// Sayfa görsellerinin genişlik / yükseklik oranı.
    public let aspectRatio: Double
    public let fit: PaywallImageComponent.Fit
    /// `nil` ise sayfalar kendiliğinden ilerlemez.
    public let autoAdvanceSeconds: Int?
    public let pages: [Page]

    public init(aspectRatio: Double, fit: PaywallImageComponent.Fit = .cover, autoAdvanceSeconds: Int? = nil, pages: [Page]) {
        self.aspectRatio = aspectRatio
        self.fit = fit
        self.autoAdvanceSeconds = autoAdvanceSeconds
        self.pages = pages
    }

    enum CodingKeys: String, CodingKey {
        case type, aspectRatio, fit, autoAdvanceSeconds, pages
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        aspectRatio = try c.decode(Double.self, forKey: .aspectRatio)
        fit = try c.decodeIfPresent(PaywallImageComponent.Fit.self, forKey: .fit) ?? .cover
        autoAdvanceSeconds = try c.decodeIfPresent(Int.self, forKey: .autoAdvanceSeconds).map { min(max($0, 3), 30) }
        pages = try c.decode([Page].self, forKey: .pages)
        guard !pages.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .pages, in: c, debugDescription: "pages boş.")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode("carousel", forKey: .type)
        try c.encode(aspectRatio, forKey: .aspectRatio)
        try c.encode(fit, forKey: .fit)
        try c.encodeIfPresent(autoAdvanceSeconds, forKey: .autoAdvanceSeconds)
        try c.encode(pages, forKey: .pages)
    }
}

// MARK: - Sekmeler

/// `tabs` bileşeni (plan anahtarı); `packages` yalnız seçili sekmenin paketlerini gösterir.
public struct PaywallTabsComponent: Sendable, Codable, Equatable {
    public struct Tab: Sendable, Codable, Equatable, Identifiable {
        public let id: String
        public let labelKey: String
        public let packageIds: [String]
        /// Sekme açılınca seçilen paket; `nil` ise ilk paket.
        public let defaultPackageId: String?

        public init(id: String, labelKey: String, packageIds: [String], defaultPackageId: String? = nil) {
            self.id = id
            self.labelKey = labelKey
            self.packageIds = packageIds
            self.defaultPackageId = defaultPackageId
        }
    }

    public let tabs: [Tab]
    public let defaultTabId: String

    public init(tabs: [Tab], defaultTabId: String) {
        self.tabs = tabs
        self.defaultTabId = defaultTabId
    }

    enum CodingKeys: String, CodingKey {
        case type, tabs, defaultTabId
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tabs = try c.decode([Tab].self, forKey: .tabs)
        defaultTabId = try c.decode(String.self, forKey: .defaultTabId)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode("tabs", forKey: .type)
        try c.encode(tabs, forKey: .tabs)
        try c.encode(defaultTabId, forKey: .defaultTabId)
    }
}

// MARK: - Koşullu görünürlük

/// Bileşenin görünme koşulu (`visibleWhen`).
public struct PaywallVisibility: Sendable, Codable, Equatable {
    /// `true` ise koşullardan birinin sağlanması yeter; `false` ise hepsi sağlanmalıdır.
    public let matchesAny: Bool
    public let conditions: [PaywallCondition]

    public init(matchesAny: Bool = false, conditions: [PaywallCondition]) {
        self.matchesAny = matchesAny
        self.conditions = conditions
    }

    /// Çözülemeyen koşul sağlanmamış sayılır: "biri yeter" kuralı boş listede hiçbir zaman sağlanmaz.
    static let never = PaywallVisibility(matchesAny: true, conditions: [])

    enum CodingKeys: String, CodingKey {
        case match, conditions
    }

    public init(from decoder: Decoder) throws {
        guard let c = try? decoder.container(keyedBy: CodingKeys.self),
              let decoded = try? c.decode([PaywallCondition].self, forKey: .conditions), !decoded.isEmpty
        else {
            self = .never
            return
        }
        conditions = decoded
        matchesAny = (try? c.decode(String.self, forKey: .match)) == "any"
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(matchesAny ? "any" : "all", forKey: .match)
        try c.encode(conditions, forKey: .conditions)
    }
}

/// Tek bir görünürlük koşulu. SDK'nın tanımadığı alan ya da işleç hiçbir zaman sağlanmaz.
public struct PaywallCondition: Sendable, Codable, Equatable {
    /// `trial`, `package`, `tab`, `platform`, `language`, `country`, `countdown` ya da `variable`.
    public let field: String
    /// `in` ya da `not_in`.
    public let `operator`: String
    public let values: [String]
    /// Yalnız `field` `variable` iken: özel değişkenin adı.
    public let name: String?

    public init(field: String, operator: String, values: [String], name: String? = nil) {
        self.field = field
        self.operator = `operator`
        self.values = values
        self.name = name
    }
}

// MARK: - Çıkış teklifi

/// Satın almadan kapatılan paywall'un yerine gösterilen ikinci ekran (sözleşme 3.4.1).
public struct PaywallExitOffer: Sendable {
    /// Çıkış teklifinin gösterim sıklığı.
    public enum Frequency: Sendable, Equatable {
        /// Uygulama açık kaldıkça bir kez.
        case session
        /// Bu cihazda verilen günde bir kez.
        case days(Int)
    }

    /// Gösterilecek teklif; `paywall` alanı ikinci ekranın belgesini taşır.
    public let offering: Offering
    public let frequency: Frequency
}

extension KeyedDecodingContainer {
    /// Medya adresleri yalnız https olabilir.
    func decodeHTTPS(_ key: Key) throws -> String {
        let value = try decode(String.self, forKey: key)
        guard URL(string: value)?.scheme?.lowercased() == "https" else {
            throw DecodingError.dataCorruptedError(forKey: key, in: self, debugDescription: "Medya adresi https olmalı.")
        }
        return value
    }
}
