import Foundation

/// Akış belgesini çizime hazır hale getiren, arayüzden bağımsız (saf) katman. Yerel ayar, yazı yönü ve renk kuralları
/// paywall ile aynıdır.
struct FlowRenderModel: Sendable {
    /// Çizilecek ekran: kaydırılan gövde ve altta sabit düğmeler.
    struct Screen: Sendable, Equatable {
        let body: [FlowComponent]
        let footer: [FlowButton]
        /// Ekran değişince erişilebilirlik odağının gideceği gövde bileşeni: başlık, yoksa ilk metin ya da soru.
        let focusIndex: Int?
    }

    let document: FlowDocument
    /// Belgeden seçilen yerel ayar etiketi (ör. `tr`, `pt-BR`).
    let localeTag: String
    let isRightToLeft: Bool
    let screens: [Screen]

    init(document: FlowDocument, preferredLanguage: String?) {
        self.document = document
        localeTag = PaywallRenderModel.selectLocale(
            preferred: preferredLanguage,
            available: Set(document.strings.keys),
            defaultLocale: document.defaultLocale
        )
        isRightToLeft = PaywallRenderModel.isRightToLeft(localeTag)
        screens = document.screens.map(Self.makeScreen)
    }

    var locale: Locale { Locale(identifier: localeTag) }
    var cornerRadius: Double { Double(min(max(document.theme.cornerRadius, 0), 32)) }

    func palette(isDark: Bool) -> PaywallResolvedPalette {
        PaywallResolvedPalette(isDark ? document.theme.dark : document.theme.light)
    }

    /// Anahtarın seçili yerel ayardaki metni; yoksa `defaultLocale` metni, o da yoksa boş metin.
    func string(_ key: String) -> String {
        document.strings[localeTag]?[key] ?? document.strings[document.defaultLocale]?[key] ?? ""
    }

    /// (ekranın sırası + 1) / ekran sayısı.
    func progress(at index: Int) -> Double {
        Double(index + 1) / Double(document.screens.count)
    }

    func skipText(_ skip: FlowSkip) -> String {
        string(skip.textKey ?? "flow.skip")
    }

    // MARK: - Ekran düzeni

    private static func makeScreen(_ screen: FlowScreen) -> Screen {
        var components = screen.components.filter { component in
            guard case .image(let image) = component else { return true }
            return URL(string: image.url)?.scheme?.lowercased() == "https"
        }
        if !hasForwardPath(screen) {
            components.append(.button(FlowButton(textKey: "flow.skip", action: .next)))
        }
        var footer: [FlowButton] = []
        while case .button(let button)? = components.last {
            footer.insert(button, at: 0)
            components.removeLast()
        }
        return Screen(body: components, footer: footer, focusIndex: focusIndex(in: components))
    }

    /// Ekranda ilerleten bir düğme, atlama ya da seçenek kaldı mı?
    private static func hasForwardPath(_ screen: FlowScreen) -> Bool {
        screen.skip != nil || screen.components.contains { component in
            switch component {
            case .button(let button): return button.action.isForward
            case .choice(let choice): return choice.options.contains { $0.action?.isForward ?? false }
            default: return false
            }
        }
    }

    private static func focusIndex(in components: [FlowComponent]) -> Int? {
        let title = components.firstIndex { component in
            if case .title = component { return true }
            return false
        }
        return title ?? components.firstIndex { component in
            switch component {
            case .subtitle, .text: return true
            case .choice(let choice): return choice.titleKey != nil
            default: return false
            }
        }
    }
}
