import Foundation

/// Paywall belgesi v1 (`contracts/paywall-v1.json`). Fiyat içermez; fiyatlar mağaza ürününden gelir.
public struct PaywallDocument: Sendable, Codable, Equatable {
    /// SDK'nın çizebildiği en yüksek şema sürümü.
    public static let supportedSchemaVersion = 1

    public let schemaVersion: Int
    /// Varsayılan yerel ayar; eksik metinler buradan tamamlanır.
    public let defaultLocale: String
    /// Kapatma düğmesi gösterilsin mi (varsayılan `true`).
    public let closeButton: Bool
    /// Yerel ayar → (anahtar → metin).
    public let strings: [String: [String: String]]
    public let theme: PaywallTheme
    public let components: [PaywallComponent]
    /// `components` ile aynı sırada görünme koşulları; `nil` ise bileşen her zaman görünür. Paketler, CTA, yasal bağlantılar ve
    /// sekmeler koşula bağlanamaz.
    public let visibility: [PaywallVisibility?]
    /// Özel değişkenler: ad → varsayılan metnin anahtarı. Metinlerde `{{custom.ad}}` olarak kullanılır.
    public let variables: [String: String]

    enum CodingKeys: String, CodingKey {
        case schemaVersion, defaultLocale, closeButton, strings, theme, components, variables
    }

    private struct Variable: Codable {
        let defaultKey: String
    }

    /// Bileşen ve aynı JSON nesnesindeki `visibleWhen` alanı.
    private struct ConditionalComponent: Codable {
        let component: PaywallComponent
        let visibleWhen: PaywallVisibility?

        enum CodingKeys: String, CodingKey { case visibleWhen }

        init(component: PaywallComponent, visibleWhen: PaywallVisibility?) {
            self.component = component
            self.visibleWhen = visibleWhen
        }

        init(from decoder: Decoder) throws {
            component = try PaywallComponent(from: decoder)
            switch component {
            case .packages, .cta, .legal, .tabs:
                visibleWhen = nil
            default:
                visibleWhen = try decoder.container(keyedBy: CodingKeys.self).decodeIfPresent(PaywallVisibility.self, forKey: .visibleWhen)
            }
        }

        func encode(to encoder: Encoder) throws {
            try component.encode(to: encoder)
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encodeIfPresent(visibleWhen, forKey: .visibleWhen)
        }
    }

    public init(
        schemaVersion: Int = PaywallDocument.supportedSchemaVersion,
        defaultLocale: String,
        closeButton: Bool = true,
        strings: [String: [String: String]],
        theme: PaywallTheme,
        components: [PaywallComponent],
        visibility: [PaywallVisibility?] = [],
        variables: [String: String] = [:]
    ) {
        self.schemaVersion = schemaVersion
        self.defaultLocale = defaultLocale
        self.closeButton = closeButton
        self.strings = strings
        self.theme = theme
        self.components = components
        self.visibility = components.indices.map { $0 < visibility.count ? visibility[$0] : nil }
        self.variables = variables
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decode(Int.self, forKey: .schemaVersion)
        defaultLocale = try c.decode(String.self, forKey: .defaultLocale)
        closeButton = try c.decodeIfPresent(Bool.self, forKey: .closeButton) ?? true
        strings = try c.decode([String: [String: String]].self, forKey: .strings)
        theme = try c.decode(PaywallTheme.self, forKey: .theme)
        let conditional = try c.decode([ConditionalComponent].self, forKey: .components)
        components = conditional.map(\.component)
        visibility = conditional.map(\.visibleWhen)
        variables = (try c.decodeIfPresent([String: Variable].self, forKey: .variables) ?? [:])
            .filter { PaywallVariables.isValidName($0.key) }
            .mapValues(\.defaultKey)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(schemaVersion, forKey: .schemaVersion)
        try c.encode(defaultLocale, forKey: .defaultLocale)
        try c.encode(closeButton, forKey: .closeButton)
        try c.encode(strings, forKey: .strings)
        try c.encode(theme, forKey: .theme)
        try c.encode(zip(components, visibility).map(ConditionalComponent.init), forKey: .components)
        if !variables.isEmpty { try c.encode(variables.mapValues(Variable.init), forKey: .variables) }
    }

    /// Belgeyi çözer. Şema sürümü desteklenenden büyükse belge çözülmeye çalışılmadan
    /// `MonaryoError.unsupportedPaywallSchema` fırlatılır; biçim bozuksa `MonaryoError.invalidPaywall`.
    public static func decode(from data: Data) throws -> PaywallDocument {
        struct Envelope: Decodable { let schemaVersion: Int }
        let envelope: Envelope
        do {
            envelope = try JSONDecoder().decode(Envelope.self, from: data)
        } catch {
            throw MonaryoError.invalidPaywall(reason: "schemaVersion okunamadı: \(error)")
        }
        guard envelope.schemaVersion <= supportedSchemaVersion else {
            throw MonaryoError.unsupportedPaywallSchema(version: envelope.schemaVersion)
        }
        let document: PaywallDocument
        do {
            document = try JSONDecoder().decode(PaywallDocument.self, from: data)
        } catch {
            throw MonaryoError.invalidPaywall(reason: String(describing: error))
        }
        try document.validate()
        return document
    }

    /// Çizim için zorunlu yapısal kuralları denetler (sözleşmedeki `x-monaryo-rules` alt kümesi).
    func validate() throws {
        guard strings[defaultLocale] != nil else {
            throw MonaryoError.invalidPaywall(reason: "strings[\(defaultLocale)] eksik.")
        }
        var packagesCount = 0, ctaCount = 0, legalCount = 0
        for component in components {
            switch component {
            case .packages(let packages):
                packagesCount += 1
                guard packages.packageIds.contains(packages.defaultPackageId) else {
                    throw MonaryoError.invalidPaywall(reason: "defaultPackageId packageIds içinde değil.")
                }
            case .cta: ctaCount += 1
            case .legal: legalCount += 1
            default: break
            }
        }
        guard packagesCount == 1, ctaCount == 1, legalCount == 1 else {
            throw MonaryoError.invalidPaywall(reason: "Belgede tam bir packages, cta ve legal bileşeni olmalıdır.")
        }
    }

    /// Belgedeki geri sayım; yoksa `nil`.
    public var countdownComponent: PaywallCountdownComponent? {
        for case .countdown(let value) in components { return value }
        return nil
    }

    /// Belgedeki sekme anahtarı; yoksa `nil`.
    public var tabsComponent: PaywallTabsComponent? {
        for case .tabs(let value) in components { return value }
        return nil
    }

    /// Belgedeki tek `packages` bileşeni.
    public var packagesComponent: PaywallPackagesComponent? {
        for case .packages(let value) in components { return value }
        return nil
    }

    /// Belgedeki tek `cta` bileşeni.
    public var ctaComponent: PaywallCTAComponent? {
        for case .cta(let value) in components { return value }
        return nil
    }

    /// Belgedeki tek `legal` bileşeni.
    public var legalComponent: PaywallLegalComponent? {
        for case .legal(let value) in components { return value }
        return nil
    }
}

/// Açık ve koyu renk düzenleri.
public struct PaywallTheme: Sendable, Codable, Equatable {
    public let light: PaywallPalette
    public let dark: PaywallPalette
    /// Köşe yarıçapı (0–32, varsayılan 12).
    public let cornerRadius: Int

    enum CodingKeys: String, CodingKey {
        case light, dark, cornerRadius
    }

    public init(light: PaywallPalette, dark: PaywallPalette, cornerRadius: Int = 12) {
        self.light = light
        self.dark = dark
        self.cornerRadius = cornerRadius
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        light = try c.decode(PaywallPalette.self, forKey: .light)
        dark = try c.decode(PaywallPalette.self, forKey: .dark)
        cornerRadius = try c.decodeIfPresent(Int.self, forKey: .cornerRadius) ?? 12
    }
}

/// Renk düzeni; değerler `#RRGGBB` ya da `#RRGGBBAA` biçimindedir.
public struct PaywallPalette: Sendable, Codable, Equatable {
    public let background: String
    public let surface: String
    public let text: String
    public let secondaryText: String
    public let accent: String
    public let onAccent: String
    public let border: String

    public init(background: String, surface: String, text: String, secondaryText: String, accent: String, onAccent: String, border: String) {
        self.background = background
        self.surface = surface
        self.text = text
        self.secondaryText = secondaryText
        self.accent = accent
        self.onAccent = onAccent
        self.border = border
    }
}

/// Paywall bileşeni.
public enum PaywallComponent: Sendable, Codable, Equatable {
    case image(PaywallImageComponent)
    case title(textKey: String)
    case subtitle(textKey: String)
    case text(textKey: String)
    case features(items: [PaywallFeatureItem])
    case packages(PaywallPackagesComponent)
    case cta(PaywallCTAComponent)
    case legal(PaywallLegalComponent)
    case spacer(size: Int)
    case countdown(PaywallCountdownComponent)
    case video(PaywallVideoComponent)
    case carousel(PaywallCarouselComponent)
    case tabs(PaywallTabsComponent)
    /// SDK sürümünün tanımadığı tür ya da 1.4.0 ile gelen bileşenlerin bozuk olanı; çizilmez.
    case unknown(type: String)

    enum CodingKeys: String, CodingKey {
        case type, textKey, items, size
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let type = try c.decode(String.self, forKey: .type)
        switch type {
        case "image": self = .image(try PaywallImageComponent(from: decoder))
        case "title": self = .title(textKey: try c.decode(String.self, forKey: .textKey))
        case "subtitle": self = .subtitle(textKey: try c.decode(String.self, forKey: .textKey))
        case "text": self = .text(textKey: try c.decode(String.self, forKey: .textKey))
        case "features": self = .features(items: try c.decode([PaywallFeatureItem].self, forKey: .items))
        case "packages": self = .packages(try PaywallPackagesComponent(from: decoder))
        case "cta": self = .cta(try PaywallCTAComponent(from: decoder))
        case "legal": self = .legal(try PaywallLegalComponent(from: decoder))
        case "spacer": self = .spacer(size: try c.decode(Int.self, forKey: .size))
        // İsteğe bağlı bileşenlerin bozuk olanı belgeyi çizilemez kılmaz; atlanır.
        case "countdown": self = (try? PaywallCountdownComponent(from: decoder)).map(Self.countdown) ?? .unknown(type: type)
        case "video": self = (try? PaywallVideoComponent(from: decoder)).map(Self.video) ?? .unknown(type: type)
        case "carousel": self = (try? PaywallCarouselComponent(from: decoder)).map(Self.carousel) ?? .unknown(type: type)
        case "tabs": self = (try? PaywallTabsComponent(from: decoder)).map(Self.tabs) ?? .unknown(type: type)
        default: self = .unknown(type: type)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .image(let value): try value.encode(to: encoder)
        case .title(let key):
            try c.encode("title", forKey: .type)
            try c.encode(key, forKey: .textKey)
        case .subtitle(let key):
            try c.encode("subtitle", forKey: .type)
            try c.encode(key, forKey: .textKey)
        case .text(let key):
            try c.encode("text", forKey: .type)
            try c.encode(key, forKey: .textKey)
        case .features(let items):
            try c.encode("features", forKey: .type)
            try c.encode(items, forKey: .items)
        case .packages(let value): try value.encode(to: encoder)
        case .cta(let value): try value.encode(to: encoder)
        case .legal(let value): try value.encode(to: encoder)
        case .spacer(let size):
            try c.encode("spacer", forKey: .type)
            try c.encode(size, forKey: .size)
        case .countdown(let value): try value.encode(to: encoder)
        case .video(let value): try value.encode(to: encoder)
        case .carousel(let value): try value.encode(to: encoder)
        case .tabs(let value): try value.encode(to: encoder)
        case .unknown(let type):
            try c.encode(type, forKey: .type)
        }
    }
}

/// `image` bileşeni.
public struct PaywallImageComponent: Sendable, Codable, Equatable {
    public enum Fit: String, Sendable, Codable, Equatable {
        case cover
        case contain
    }

    public let url: String
    /// Genişlik / yükseklik.
    public let aspectRatio: Double
    public let fit: Fit
    /// Erişilebilirlik etiketinin anahtarı; yoksa görsel dekoratiftir.
    public let altKey: String?

    enum CodingKeys: String, CodingKey {
        case type, url, aspectRatio, fit, altKey
    }

    public init(url: String, aspectRatio: Double, fit: Fit = .cover, altKey: String? = nil) {
        self.url = url
        self.aspectRatio = aspectRatio
        self.fit = fit
        self.altKey = altKey
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        url = try c.decode(String.self, forKey: .url)
        aspectRatio = try c.decode(Double.self, forKey: .aspectRatio)
        fit = try c.decodeIfPresent(Fit.self, forKey: .fit) ?? .cover
        altKey = try c.decodeIfPresent(String.self, forKey: .altKey)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode("image", forKey: .type)
        try c.encode(url, forKey: .url)
        try c.encode(aspectRatio, forKey: .aspectRatio)
        try c.encode(fit, forKey: .fit)
        try c.encodeIfPresent(altKey, forKey: .altKey)
    }
}

/// `features` bileşenindeki tek madde.
public struct PaywallFeatureItem: Sendable, Codable, Equatable {
    public enum Icon: String, Sendable, Codable, Equatable, CaseIterable {
        case check, star, sparkle, lock, bolt, heart, gift, shield, cloud, infinity
    }

    public let icon: Icon
    public let titleKey: String
    public let bodyKey: String?

    public init(icon: Icon, titleKey: String, bodyKey: String? = nil) {
        self.icon = icon
        self.titleKey = titleKey
        self.bodyKey = bodyKey
    }
}

/// `packages` bileşeni.
public struct PaywallPackagesComponent: Sendable, Codable, Equatable {
    public enum Style: String, Sendable, Codable, Equatable {
        case list
        case cards
    }

    public let packageIds: [String]
    public let defaultPackageId: String
    public let style: Style
    public let showPricePerMonth: Bool
    /// Paket kimliği → rozet metninin anahtarı.
    public let badges: [String: String]

    enum CodingKeys: String, CodingKey {
        case type, packageIds, defaultPackageId, style, showPricePerMonth, badges
    }

    public init(packageIds: [String], defaultPackageId: String, style: Style = .list, showPricePerMonth: Bool = true, badges: [String: String] = [:]) {
        self.packageIds = packageIds
        self.defaultPackageId = defaultPackageId
        self.style = style
        self.showPricePerMonth = showPricePerMonth
        self.badges = badges
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        packageIds = try c.decode([String].self, forKey: .packageIds)
        defaultPackageId = try c.decode(String.self, forKey: .defaultPackageId)
        style = try c.decodeIfPresent(Style.self, forKey: .style) ?? .list
        showPricePerMonth = try c.decodeIfPresent(Bool.self, forKey: .showPricePerMonth) ?? true
        badges = try c.decodeIfPresent([String: String].self, forKey: .badges) ?? [:]
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode("packages", forKey: .type)
        try c.encode(packageIds, forKey: .packageIds)
        try c.encode(defaultPackageId, forKey: .defaultPackageId)
        try c.encode(style, forKey: .style)
        try c.encode(showPricePerMonth, forKey: .showPricePerMonth)
        try c.encode(badges, forKey: .badges)
    }
}

/// `cta` bileşeni.
public struct PaywallCTAComponent: Sendable, Codable, Equatable {
    public let textKey: String
    /// Seçili pakette ücretsiz deneme varsa kullanılan metnin anahtarı.
    public let trialTextKey: String?

    enum CodingKeys: String, CodingKey {
        case type, textKey, trialTextKey
    }

    public init(textKey: String, trialTextKey: String? = nil) {
        self.textKey = textKey
        self.trialTextKey = trialTextKey
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        textKey = try c.decode(String.self, forKey: .textKey)
        trialTextKey = try c.decodeIfPresent(String.self, forKey: .trialTextKey)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode("cta", forKey: .type)
        try c.encode(textKey, forKey: .textKey)
        try c.encodeIfPresent(trialTextKey, forKey: .trialTextKey)
    }
}

/// `legal` bileşeni. "Satın alımları geri yükle" her zaman gösterilir.
public struct PaywallLegalComponent: Sendable, Codable, Equatable {
    public let termsUrl: String
    public let privacyUrl: String
    public let footnoteKey: String?

    enum CodingKeys: String, CodingKey {
        case type, termsUrl, privacyUrl, restore, footnoteKey
    }

    public init(termsUrl: String, privacyUrl: String, footnoteKey: String? = nil) {
        self.termsUrl = termsUrl
        self.privacyUrl = privacyUrl
        self.footnoteKey = footnoteKey
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        termsUrl = try c.decode(String.self, forKey: .termsUrl)
        privacyUrl = try c.decode(String.self, forKey: .privacyUrl)
        footnoteKey = try c.decodeIfPresent(String.self, forKey: .footnoteKey)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode("legal", forKey: .type)
        try c.encode(termsUrl, forKey: .termsUrl)
        try c.encode(privacyUrl, forKey: .privacyUrl)
        try c.encode(true, forKey: .restore)
        try c.encodeIfPresent(footnoteKey, forKey: .footnoteKey)
    }
}
