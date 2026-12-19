import Foundation

/// Yayındaki karşılama akışı (`GET /sdk/v1/flows/{flowId}`, sözleşme 3.13.1).
public struct MonaryoFlow: Sendable, Equatable, Identifiable, Decodable {
    /// Konsoldaki kalıcı kimlik.
    public let id: String
    /// Yayınlanmış sürüm numarası.
    public let version: Int
    public let document: FlowDocument
    /// Sunucunun gönderdiği belge, hiçbir alanı atlanmadan (`contracts/flow-v1.json`). Sarmalayıcılar belgeyi kendi
    /// katmanlarına bununla taşır; tip güvenli erişim için `document` kullanılır.
    public let rawDocument: JSONValue

    private enum CodingKeys: String, CodingKey {
        case id, version, document
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        version = try container.decode(Int.self, forKey: .version)
        document = try container.decode(FlowDocument.self, forKey: .document)
        rawDocument = try container.decode(JSONValue.self, forKey: .document)
    }
}

/// Akış belgesi v1 (`contracts/flow-v1.json`).
///
/// Çözme hoşgörülüdür: tanınmayan ya da bozuk bileşen atlanır, eylemi tanınmayan düğme düşer, seçenek eylemsiz sayılır.
/// Şema sürümü 1 değilse ya da çizilebilir hiçbir ekran kalmazsa belge çözülemez.
public struct FlowDocument: Sendable, Equatable, Decodable {
    /// SDK'nın çizebildiği şema sürümü.
    public static let supportedSchemaVersion = 1

    public let schemaVersion: Int
    /// Varsayılan yerel ayar; eksik metinler buradan tamamlanır.
    public let defaultLocale: String
    /// Üstte ilerleme çubuğu gösterilsin mi (varsayılan `true`).
    public let progressBar: Bool
    /// Geçmiş varken üstte geri düğmesi gösterilsin mi (varsayılan `true`).
    public let backButton: Bool
    /// Üstte kapatma düğmesi gösterilsin mi (varsayılan `true`).
    public let closeButton: Bool
    /// Yerel ayar → (anahtar → metin).
    public let strings: [String: [String: String]]
    public let theme: PaywallTheme
    /// Akış ilk öğeyle başlar.
    public let screens: [FlowScreen]

    enum CodingKeys: String, CodingKey {
        case schemaVersion, defaultLocale, progressBar, backButton, closeButton, strings, theme, screens
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decode(Int.self, forKey: .schemaVersion)
        guard schemaVersion == Self.supportedSchemaVersion else {
            throw DecodingError.dataCorruptedError(
                forKey: .schemaVersion, in: c, debugDescription: "Desteklenmeyen akış şeması: \(schemaVersion)"
            )
        }
        defaultLocale = try c.decode(String.self, forKey: .defaultLocale)
        progressBar = try c.decodeIfPresent(Bool.self, forKey: .progressBar) ?? true
        backButton = try c.decodeIfPresent(Bool.self, forKey: .backButton) ?? true
        closeButton = try c.decodeIfPresent(Bool.self, forKey: .closeButton) ?? true
        strings = try c.decode([String: [String: String]].self, forKey: .strings)
        guard strings[defaultLocale] != nil else {
            throw DecodingError.dataCorruptedError(forKey: .strings, in: c, debugDescription: "strings[\(defaultLocale)] eksik")
        }
        theme = try c.decode(PaywallTheme.self, forKey: .theme)

        let decoded = try c.decode([Lossy<FlowScreen>].self, forKey: .screens).compactMap(\.value)
        guard decoded.contains(where: { !$0.components.isEmpty }) else {
            throw DecodingError.dataCorruptedError(forKey: .screens, in: c, debugDescription: "Çizilebilir ekran yok")
        }
        let screenIDs = Set(decoded.map(\.id))
        screens = decoded.map { $0.keepingTargets(in: screenIDs) }
    }
}

/// Akıştaki bir ekran.
public struct FlowScreen: Sendable, Equatable, Identifiable, Decodable {
    public let id: String
    /// Üst köşedeki atlama düğmesi; yoksa `nil`.
    public let skip: FlowSkip?
    /// SDK'nın tanıdığı bileşenler, belge sırasıyla.
    public let components: [FlowComponent]

    enum CodingKeys: String, CodingKey {
        case id, skip, components
    }

    init(id: String, skip: FlowSkip?, components: [FlowComponent]) {
        self.id = id
        self.skip = skip
        self.components = components
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        skip = try? c.decodeIfPresent(FlowSkip.self, forKey: .skip)
        components = try c.decode([Lossy<FlowComponent>].self, forKey: .components).compactMap(\.value)
    }

    /// Ekrandaki sorular.
    public var questions: [FlowChoice] {
        components.compactMap { component in
            if case .choice(let choice) = component { return choice }
            return nil
        }
    }

    /// Hedefi bulunmayan `goTo` eylemleri tanınmayan eylem gibi düşürülür.
    func keepingTargets(in screenIDs: Set<String>) -> FlowScreen {
        func isUsable(_ action: FlowAction) -> Bool {
            guard case .goTo(let target) = action else { return true }
            return target != id && screenIDs.contains(target)
        }
        return FlowScreen(
            id: id,
            skip: skip.flatMap { isUsable($0.action) ? $0 : nil },
            components: components.compactMap { component in
                switch component {
                case .button(let button):
                    return isUsable(button.action) ? component : nil
                case .choice(var choice):
                    choice.options = choice.options.map { option in
                        var option = option
                        option.action = option.action.flatMap { isUsable($0) ? $0 : nil }
                        return option
                    }
                    return .choice(choice)
                default:
                    return component
                }
            }
        )
    }
}

/// Ekranın atlama düğmesi. Yanıt göndermez, zorunlu soruyu beklemez.
public struct FlowSkip: Sendable, Equatable, Decodable {
    public let action: FlowAction
    /// Verilmezse `flow.skip` metni kullanılır.
    public let textKey: String?

    enum CodingKeys: String, CodingKey {
        case action, textKey
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        action = try c.decode(FlowAction.self, forKey: .action)
        switch action {
        case .next, .goTo, .complete, .close: break
        default:
            throw DecodingError.dataCorruptedError(forKey: .action, in: c, debugDescription: "Atlama bu eylemi desteklemez")
        }
        textKey = try? c.decodeIfPresent(String.self, forKey: .textKey)
    }
}

/// Akış bileşeni. Minor sürümlerde yeni türler eklenebilir; `switch` içinde `default` kullanın.
public enum FlowComponent: Sendable, Equatable, Decodable {
    case icon(PaywallFeatureItem.Icon)
    case image(PaywallImageComponent)
    case title(textKey: String)
    case subtitle(textKey: String)
    case text(textKey: String)
    case features(items: [FlowFeatureItem])
    case spacer(size: Int)
    /// `singleChoice` ya da `multiChoice` sorusu.
    case choice(FlowChoice)
    case button(FlowButton)

    enum CodingKeys: String, CodingKey {
        case type, icon, textKey, items, size, url, aspectRatio, fit, altKey
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let type = try c.decode(String.self, forKey: .type)
        switch type {
        case "icon": self = .icon(try c.decode(PaywallFeatureItem.Icon.self, forKey: .icon))
        case "image":
            self = .image(PaywallImageComponent(
                url: try c.decode(String.self, forKey: .url),
                aspectRatio: try c.decode(Double.self, forKey: .aspectRatio),
                fit: (try? c.decodeIfPresent(PaywallImageComponent.Fit.self, forKey: .fit)) ?? .cover,
                altKey: try? c.decodeIfPresent(String.self, forKey: .altKey)
            ))
        case "title": self = .title(textKey: try c.decode(String.self, forKey: .textKey))
        case "subtitle": self = .subtitle(textKey: try c.decode(String.self, forKey: .textKey))
        case "text": self = .text(textKey: try c.decode(String.self, forKey: .textKey))
        case "features":
            self = .features(items: try c.decode([Lossy<FlowFeatureItem>].self, forKey: .items).compactMap(\.value))
        case "spacer": self = .spacer(size: try c.decode(Int.self, forKey: .size))
        case "singleChoice": self = .choice(try FlowChoice(from: decoder, allowsMultiple: false))
        case "multiChoice": self = .choice(try FlowChoice(from: decoder, allowsMultiple: true))
        case "button": self = .button(try FlowButton(from: decoder))
        default:
            throw DecodingError.dataCorruptedError(forKey: .type, in: c, debugDescription: "Tanınmayan bileşen: \(type)")
        }
    }
}

/// `features` bileşenindeki tek madde.
public struct FlowFeatureItem: Sendable, Equatable, Decodable {
    /// SDK'nın tanımadığı simgede `nil`; madde simgesiz çizilir.
    public let icon: PaywallFeatureItem.Icon?
    public let titleKey: String
    public let bodyKey: String?

    enum CodingKeys: String, CodingKey {
        case icon, titleKey, bodyKey
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        icon = try? c.decodeIfPresent(PaywallFeatureItem.Icon.self, forKey: .icon)
        titleKey = try c.decode(String.self, forKey: .titleKey)
        bodyKey = try? c.decodeIfPresent(String.self, forKey: .bodyKey)
    }
}

/// Tek ya da çok seçimli soru.
public struct FlowChoice: Sendable, Equatable, Identifiable {
    public let id: String
    /// Sorunun metni; ekran başlığı soruyu zaten soruyorsa `nil`.
    public let titleKey: String?
    /// `true` iken yanıtlanmadan ilerleten düğmeler etkin olmaz.
    public let isRequired: Bool
    /// Sunucunun yanıtı yazdığı abone özniteliği; SDK ayrıca öznitelik yazmaz.
    public let attributeKey: String?
    public internal(set) var options: [FlowOption]
    public let allowsMultiple: Bool

    private enum CodingKeys: String, CodingKey {
        case id, titleKey, required, attributeKey, options
    }

    init(from decoder: Decoder, allowsMultiple: Bool) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        titleKey = try? c.decodeIfPresent(String.self, forKey: .titleKey)
        isRequired = (try? c.decodeIfPresent(Bool.self, forKey: .required)) ?? true
        attributeKey = try? c.decodeIfPresent(String.self, forKey: .attributeKey)
        let decoded = try c.decode([Lossy<FlowOption>].self, forKey: .options).compactMap(\.value)
        guard !decoded.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .options, in: c, debugDescription: "Seçenek yok")
        }
        self.allowsMultiple = allowsMultiple
        options = decoded.map { option in
            var option = option
            if allowsMultiple { option.action = nil }
            return option
        }
    }
}

/// Soru seçeneği.
public struct FlowOption: Sendable, Equatable, Identifiable, Decodable {
    public let id: String
    public let textKey: String
    public let icon: PaywallFeatureItem.Icon?
    /// Verilirse seçeneğe dokunmak yanıtı kaydeder ve eylemi hemen çalıştırır.
    public internal(set) var action: FlowAction?

    enum CodingKeys: String, CodingKey {
        case id, textKey, icon, action
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        textKey = try c.decode(String.self, forKey: .textKey)
        icon = try? c.decodeIfPresent(PaywallFeatureItem.Icon.self, forKey: .icon)
        let decoded = try? c.decodeIfPresent(FlowAction.self, forKey: .action)
        switch decoded {
        case .back, .openURL: action = nil
        default: action = decoded
        }
    }
}

/// `button` bileşeni. Bileşen listesinin sonundaki art arda düğmeler altta sabit çizilir.
public struct FlowButton: Sendable, Equatable, Decodable {
    public enum Style: String, Sendable, Decodable {
        case primary, secondary, link
    }

    public let textKey: String
    public let style: Style
    public let action: FlowAction

    enum CodingKeys: String, CodingKey {
        case textKey, style, action
    }

    init(textKey: String, style: Style = .primary, action: FlowAction) {
        self.textKey = textKey
        self.style = style
        self.action = action
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        textKey = try c.decode(String.self, forKey: .textKey)
        style = (try? c.decodeIfPresent(Style.self, forKey: .style)) ?? .primary
        action = try c.decode(FlowAction.self, forKey: .action)
    }
}

/// Düğme, seçenek ya da atlama eylemi. Minor sürümlerde yeni eylemler eklenebilir; `switch` içinde `default` kullanın.
public enum FlowAction: Sendable, Equatable, Decodable {
    /// Paywall ya da izin penceresi kapandıktan sonra ne olacağı.
    public enum Continuation: String, Sendable, Decodable {
        case next, complete, stay
    }

    /// Listedeki sonraki ekran; son ekranda akışı tamamlar.
    case next
    case goTo(screenID: String)
    /// Geçmişteki önceki ekran; ilk ekranda etkisizdir.
    case back
    case complete
    case close
    case showPaywall(placement: String, then: Continuation)
    case openURL(URL)
    case requestNotifications(then: Continuation)

    enum CodingKeys: String, CodingKey {
        case type, screenId, placement, then, url
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let type = try c.decode(String.self, forKey: .type)
        let then = (try? c.decodeIfPresent(Continuation.self, forKey: .then)) ?? .next
        switch type {
        case "next": self = .next
        case "goTo": self = .goTo(screenID: try c.decode(String.self, forKey: .screenId))
        case "back": self = .back
        case "complete": self = .complete
        case "close": self = .close
        case "showPaywall": self = .showPaywall(placement: try c.decode(String.self, forKey: .placement), then: then)
        case "openUrl":
            guard let url = URL(string: try c.decode(String.self, forKey: .url)), url.scheme?.lowercased() == "https" else {
                throw DecodingError.dataCorruptedError(forKey: .url, in: c, debugDescription: "Yalnız https bağlantılar açılır")
            }
            self = .openURL(url)
        case "requestNotifications": self = .requestNotifications(then: then)
        default:
            throw DecodingError.dataCorruptedError(forKey: .type, in: c, debugDescription: "Tanınmayan eylem: \(type)")
        }
    }

    /// Kullanıcıyı ekrandan ileri götürür mü (`x-monaryo-rules`: çıkmaz yoktur)?
    var isForward: Bool {
        switch self {
        case .next, .goTo, .complete, .close: return true
        case .showPaywall(_, let then), .requestNotifications(let then): return then != .stay
        case .back, .openURL: return false
        }
    }

    /// Zorunlu soru yanıtlanmadan çalışmayan eylem mi?
    var requiresAnswers: Bool {
        switch self {
        case .next, .goTo, .complete, .showPaywall, .requestNotifications: return true
        case .back, .close, .openURL: return false
        }
    }
}

/// Çözülemeyen liste öğesini hata yerine `nil` yapar.
private struct Lossy<Value: Decodable>: Decodable {
    let value: Value?

    init(from decoder: Decoder) throws {
        value = try? Value(from: decoder)
    }
}
