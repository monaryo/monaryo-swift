import Foundation

/// Belge dışındaki, çizimi etkileyen değerler.
struct PaywallInputs: Sendable, Equatable {
    var selectedTabID: String?
    var countdownEnded = false
    /// `PaywallVariables.sanitize` sonucundaki özel değişkenler.
    var variables: [String: String] = [:]
    /// Görünürlük koşulları için teklif isteğinde gönderilen ülke.
    var country: String?
}

/// Paywall belgesini çizime hazır hale getiren, arayüzden bağımsız (saf) katman.
///
/// Yerel ayar seçimi, yazı yönü, renk düzeni, yer tutucuların doldurulması ve mağazada bulunmayan
/// paketlerin atlanması burada yapılır; SwiftUI görünümü yalnız bu modelin çıktısını çizer.
struct PaywallRenderModel: Sendable {
    /// Sağdan sola yazılan dillerin alt etiketleri (`contracts/paywall-v1.json`, x-monaryo-rules).
    static let rightToLeftLanguages: Set<String> = ["ar", "fa", "he", "ur", "ps", "sd", "yi", "dv", "ug"]

    /// Gösterilen, satın alınan ve olaylara yazılan teklif; geri sayım bitince belgenin geçtiği teklif olur.
    let offering: Offering
    let paywall: PaywallInfo
    let document: PaywallDocument
    /// Belgeden seçilen yerel ayar etiketi (ör. `tr`, `pt-BR`).
    let localeTag: String
    let isRightToLeft: Bool
    /// Çizilecek bileşenler (tanınmayan türler ve geçersiz görseller çıkarılmış, belge sırasıyla).
    let components: [PaywallComponent]
    /// `components` ile aynı sırada görünme koşulları.
    private let visibility: [PaywallVisibility?]
    let packagesComponent: PaywallPackagesComponent
    let cta: PaywallCTAComponent
    let legal: PaywallLegalComponent
    /// Mağazada ve seçili sekmede bulunan paketler, belgedeki sırayla.
    let packageOptions: [PaywallPackageOption]
    /// Başlangıçta seçili paket: belgedeki (sekme varsa sekmedeki) varsayılan mağazada varsa o, yoksa ilk paket.
    let defaultPackageID: String
    /// Sekme anahtarında gösterilecek sekmeler; anahtar gösterilmeyecekse boş.
    let tabs: [PaywallTabsComponent.Tab]
    let selectedTab: PaywallTabsComponent.Tab?
    let sdkStrings: PaywallStrings
    /// Geri sayım bittiyse `true`; belgede geri sayım yoksa `nil`.
    let countdownEnded: Bool?
    private let inputs: PaywallInputs
    /// Cihazın dil etiketi; görünürlük koşulları içindir.
    private let languageTag: String?

    /// - Throws: Teklifte paywall yoksa ya da hiç paket kalmazsa `MonaryoError.paywallUnavailable`;
    ///   şema desteklenmiyorsa `MonaryoError.unsupportedPaywallSchema`; belge bozuksa `MonaryoError.invalidPaywall`.
    init(offering main: Offering, preferredLanguage: String?, inputs: PaywallInputs = PaywallInputs()) throws {
        guard let paywall = main.paywall else {
            throw MonaryoError.paywallUnavailable(reason: "'\(main.identifier)' teklifinde yayınlanmış paywall yok.")
        }
        let document = try paywall.document()
        guard let packagesComponent = document.packagesComponent,
              let cta = document.ctaComponent,
              let legal = document.legalComponent
        else {
            throw MonaryoError.invalidPaywall(reason: "packages, cta ve legal bileşenleri zorunludur.")
        }

        let localeTag = Self.selectLocale(
            preferred: preferredLanguage,
            available: Set(document.strings.keys),
            defaultLocale: document.defaultLocale
        )
        let locale = Locale(identifier: localeTag)

        // Süre dolunca paketler, fiyatlar, satın alma ve olaylar belgenin gösterdiği teklife geçer.
        var linked: Offering?
        if inputs.countdownEnded, case .offering(let identifier)? = document.countdownComponent?.onEnd {
            linked = paywall.linkedOfferings[identifier]?.with(paywall: paywall)
        }
        let offering = linked ?? main

        // Mağazada bulunmayan paketler atlanır; hiç kalmazsa paywall çizilmez.
        var packages = packagesComponent.packageIds.compactMap(offering.package(identifier:))
        if packages.isEmpty, linked != nil { packages = offering.availablePackages }
        // Seçilecek tek sekme kaldıysa anahtar anlamsızdır; bütün paketler listelenir.
        var tabs = (document.tabsComponent?.tabs ?? []).filter { tab in packages.contains { tab.packageIds.contains($0.identifier) } }
        if tabs.count < 2 { tabs = [] }
        let selectedTab = tabs.first { $0.id == inputs.selectedTabID }
            ?? tabs.first { $0.id == document.tabsComponent?.defaultTabId }
            ?? tabs.first
        if let selectedTab { packages = packages.filter { selectedTab.packageIds.contains($0.identifier) } }
        let options = packages.map { package in
            PaywallPackageOption(
                package: package,
                locale: locale,
                badgeKey: packagesComponent.badges[package.identifier],
                showPricePerMonthSetting: packagesComponent.showPricePerMonth
            )
        }
        guard let first = options.first else {
            throw MonaryoError.paywallUnavailable(reason: "Paywall'daki paketlerin hiçbiri mağazada bulunamadı.")
        }
        let preferredPackageID = selectedTab == nil ? packagesComponent.defaultPackageId : selectedTab?.defaultPackageId

        self.offering = offering
        self.paywall = paywall
        self.document = document
        self.localeTag = localeTag
        self.isRightToLeft = Self.isRightToLeft(localeTag)
        self.packagesComponent = packagesComponent
        self.cta = cta
        self.legal = legal
        self.packageOptions = options
        self.defaultPackageID = options.first { $0.id == preferredPackageID }?.id ?? first.id
        self.tabs = tabs
        self.selectedTab = selectedTab
        self.sdkStrings = .forLocale(localeTag)
        self.countdownEnded = document.countdownComponent.map { _ in inputs.countdownEnded }
        self.inputs = inputs
        self.languageTag = preferredLanguage.map(DeviceContext.normalizedLanguageTag)
        let drawable = zip(document.components, document.visibility).filter { component, _ in
            switch component {
            case .unknown: return false
            case .image(let image): return URL(string: image.url)?.scheme?.lowercased() == "https"
            default: return true
            }
        }
        self.components = drawable.map(\.0)
        self.visibility = drawable.map(\.1)
    }

    // MARK: - Görünürlük

    /// Koşulu sağlanmayan, seçeneği kalmayan ya da süresi dolan bileşen çizilmez. Öbür bileşenlerin sırası değişmez.
    func isVisible(at index: Int, packageID: String?) -> Bool {
        switch components[index] {
        case .tabs:
            return selectedTab != nil
        case .countdown(let countdown) where countdownEnded == true:
            guard case .text = countdown.onEnd else { return false }
        default:
            break
        }
        guard let visibility = visibility[index] else { return true }
        let option = packageID.flatMap(option(for:)) ?? option(for: defaultPackageID)
        return PaywallConditionContext(
            trialEligible: option?.hasFreeTrial ?? false,
            packageID: option?.id ?? "",
            tabID: selectedTab?.id,
            language: languageTag,
            country: inputs.country,
            countdownEnded: countdownEnded,
            // Koşul çeviriden etkilenmesin diye varsayılan, ana dildeki metinle karşılaştırılır.
            variable: { name in
                inputs.variables[name] ?? document.variables[name].flatMap { document.strings[document.defaultLocale]?[$0] }
            }
        ).isVisible(visibility)
    }

    // MARK: - Yerel ayar ve yön

    /// Yerel ayar seçimi: cihazın tam etiketi (pt-BR) → kısaltılmış etiketler (zh-Hant-TW → zh-Hant) →
    /// dil alt etiketi (pt) → `defaultLocale`.
    static func selectLocale(preferred: String?, available: Set<String>, defaultLocale: String) -> String {
        guard let preferred else { return defaultLocale }
        var parts = DeviceContext.normalizedLanguageTag(preferred).split(separator: "-").map(String.init)
        let lowercasedAvailable = Dictionary(available.map { ($0.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
        while !parts.isEmpty {
            let candidate = parts.joined(separator: "-")
            if available.contains(candidate) { return candidate }
            if let match = lowercasedAvailable[candidate.lowercased()] { return match }
            parts.removeLast()
        }
        return defaultLocale
    }

    /// Seçilen yerel ayarın dil alt etiketi RTL listesindeyse `true`.
    static func isRightToLeft(_ localeTag: String) -> Bool {
        let language = localeTag.split(separator: "-").first.map { $0.lowercased() } ?? ""
        return rightToLeftLanguages.contains(language)
    }

    /// SwiftUI ortamına verilecek yerel ayar.
    var locale: Locale { Locale(identifier: localeTag) }

    // MARK: - Renk düzeni

    /// Cihaz koyu temadaysa `theme.dark`, değilse `theme.light`.
    func palette(isDark: Bool) -> PaywallResolvedPalette {
        PaywallResolvedPalette(isDark ? document.theme.dark : document.theme.light)
    }

    var cornerRadius: Double { Double(min(max(document.theme.cornerRadius, 0), 32)) }

    // MARK: - Metinler

    /// Anahtarın seçili yerel ayardaki metni; yoksa `defaultLocale` metni, o da yoksa boş metin.
    func string(_ key: String) -> String {
        if let value = document.strings[localeTag]?[key] { return value }
        return document.strings[document.defaultLocale]?[key] ?? ""
    }

    /// Anahtarın metni, yer tutucular verilen paketin değerleriyle doldurulmuş olarak.
    func text(_ key: String, packageID: String?) -> String {
        let raw = string(key)
        guard let option = packageID.flatMap(option(for:)) ?? option(for: defaultPackageID) else { return raw }
        return option.placeholders.apply(to: raw, variables: variables)
    }

    /// Anahtarı ya da metni olmayan isteğe bağlı metin `nil`dir.
    func optionalText(_ key: String?, packageID: String?) -> String? {
        guard let value = key.map({ text($0, packageID: packageID) }), !value.isEmpty else { return nil }
        return value
    }

    /// `{{custom.ad}}` değerleri: uygulamanın verdiği, yoksa belgenin varsayılan metni.
    private var variables: [String: String] {
        Dictionary(uniqueKeysWithValues: document.variables.map { name, key in (name, inputs.variables[name] ?? string(key)) })
    }

    /// CTA metni: seçili pakette ücretsiz deneme varsa ve `trialTextKey` tanımlıysa deneme metni.
    func ctaText(packageID: String?) -> String {
        let option = packageID.flatMap(option(for:)) ?? option(for: defaultPackageID)
        if let option, option.hasFreeTrial, let trialKey = cta.trialTextKey {
            return text(trialKey, packageID: option.id)
        }
        return text(cta.textKey, packageID: option?.id)
    }

    func option(for packageID: String) -> PaywallPackageOption? {
        packageOptions.first { $0.id == packageID }
    }

    /// Paket rozetinin metni (yer tutucular doldurulmuş).
    func badgeText(for option: PaywallPackageOption) -> String? {
        guard let key = option.badgeKey else { return nil }
        let value = text(key, packageID: option.id)
        return value.isEmpty ? nil : value
    }

    /// Paket satırının ekran okuyucu etiketi.
    func accessibilityLabel(for option: PaywallPackageOption) -> String {
        [badgeText(for: option), option.title, option.priceLine, option.pricePerMonthLine]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
    }

    var termsURL: URL? { URL(string: legal.termsUrl) }
    var privacyURL: URL? { URL(string: legal.privacyUrl) }

    /// Özellik simgesinin SF Symbols adı.
    static func symbolName(for icon: PaywallFeatureItem.Icon) -> String {
        switch icon {
        case .check: return "checkmark.circle.fill"
        case .star: return "star.fill"
        case .sparkle: return "sparkles"
        case .lock: return "lock.fill"
        case .bolt: return "bolt.fill"
        case .heart: return "heart.fill"
        case .gift: return "gift.fill"
        case .shield: return "checkmark.shield.fill"
        case .cloud: return "cloud.fill"
        case .infinity: return "infinity"
        }
    }
}

// MARK: - Paket seçeneği

/// Paywall'da gösterilen, mağaza ürünüyle eşleşmiş paket.
struct PaywallPackageOption: Sendable, Identifiable {
    let package: Package
    let placeholders: PaywallPlaceholderValues
    let badgeKey: String?
    /// Kullanıcı uygunsa ve tanıtım teklifi ücretsiz denemeyse `true`.
    let hasFreeTrial: Bool
    /// Aylık karşılık satırı gösterilsin mi (ayar açık ve dönem bir aydan uzun).
    let showsPricePerMonth: Bool
    /// "ay" biriminin yerelleştirilmiş adı (aylık karşılık satırı için).
    let monthUnit: String

    var id: String { package.identifier }

    init(package: Package, locale: Locale, badgeKey: String?, showPricePerMonthSetting: Bool) {
        let product = package.storeProduct
        self.package = package
        self.placeholders = PaywallPlaceholderValues(product: product, locale: locale)
        self.badgeKey = badgeKey
        self.hasFreeTrial = product.introductoryOffer?.trialDays != nil
        let months = product.subscriptionPeriod?.monthsEquivalent ?? 0
        self.showsPricePerMonth = showPricePerMonthSetting && months > 1 && !placeholders.pricePerMonth.isEmpty
        self.monthUnit = PaywallPlaceholderValues.localizedPeriod(SubscriptionPeriodInfo(value: 1, unit: .month), locale: locale)
    }

    /// Satır başlığı: mağazadaki ürün adı.
    var title: String { placeholders.productName }

    /// "₺599,99 / yıl" biçiminde fiyat satırı; abonelik değilse yalnız fiyat.
    var priceLine: String {
        // Test Store ürünlerinin fiyatı yoktur; yalnız dönem yazılır.
        if placeholders.price.isEmpty { return placeholders.period }
        return placeholders.period.isEmpty ? placeholders.price : "\(placeholders.price) / \(placeholders.period)"
    }

    /// "₺49,99 / ay" biçiminde aylık karşılık satırı.
    var pricePerMonthLine: String? {
        showsPricePerMonth ? "\(placeholders.pricePerMonth) / \(monthUnit)" : nil
    }
}

// MARK: - Yer tutucular

/// `{{price}}`, `{{period}}`, `{{pricePerMonth}}`, `{{trialDays}}`, `{{productName}}` değerleri.
struct PaywallPlaceholderValues: Sendable, Equatable {
    let price: String
    let period: String
    let pricePerMonth: String
    let trialDays: String
    let productName: String

    init(price: String, period: String, pricePerMonth: String, trialDays: String, productName: String) {
        self.price = price
        self.period = period
        self.pricePerMonth = pricePerMonth
        self.trialDays = trialDays
        self.productName = productName
    }

    /// Mağaza ürününden üretir. Fiyatlar ürünün mağaza yerel ayarıyla, dönem ve gün sayısı paywall'un
    /// seçilen yerel ayarıyla biçimlendirilir.
    init(product: StoreProduct, locale: Locale) {
        self.price = product.localizedPriceString
        self.productName = product.localizedTitle
        if let period = product.subscriptionPeriod {
            self.period = Self.localizedPeriod(period, locale: locale)
            self.pricePerMonth = Self.pricePerMonth(product: product, period: period)
        } else {
            self.period = ""
            self.pricePerMonth = ""
        }
        if let days = product.introductoryOffer?.trialDays {
            self.trialDays = days.formatted(.number.locale(locale))
        } else {
            self.trialDays = ""
        }
    }

    /// Metindeki yer tutucuları doldurur. Değeri boş olan yer tutucu, bitişiğindeki ayraçla (`/`, `·`, `-` …) birlikte
    /// kaldırılır ve boşluklar toparlanır; böylece fiyatsız ürünlerde (ör. Test Store) "/ yıl ile devam et" gibi yarım
    /// metin kalmaz. Metin tek geçişte doldurulur: değerin içindeki `{{…}}` yeniden açılmaz; tanınmayan yer tutucu olduğu gibi
    /// kalır. Kural JS SDK'sındaki `fillPaywallPlaceholders` ile aynıdır.
    ///
    /// - Parameter variables: Özel değişkenler (`{{custom.ad}}`).
    func apply(to text: String, variables: [String: String] = [:]) -> String {
        guard text.contains("{{") else { return text }
        var values = [
            "price": price, "period": period, "pricePerMonth": pricePerMonth,
            "trialDays": trialDays, "productName": productName,
        ]
        for (name, value) in variables { values["custom.\(name)"] = value }
        var result = ""
        var hasMissing = false
        var rest = text[...]
        while let open = rest.range(of: "{{"), let close = rest[open.upperBound...].range(of: "}}") {
            result += rest[..<open.lowerBound]
            if let value = values[String(rest[open.upperBound..<close.lowerBound])] {
                if value.isEmpty { hasMissing = true }
                result += value.isEmpty ? Self.missingMarker : value
                rest = rest[close.upperBound...]
            } else {
                result += "{"
                rest = rest[rest.index(after: open.lowerBound)...]
            }
        }
        result += rest
        guard hasMissing else { return result }
        let separator = "[/·•|–—\\-]"
        let marker = "\\x00"
        let steps: [(String, String)] = [
            // İki yanında da ayraç varsa soldaki kalır; yalnız bir yanında varsa o ayraç da gider.
            ("(\\s*\(separator)\\s*)\(marker)\\s*\(separator)", "$1"),
            ("(?:\\s*\(separator)\\s*)?\(marker)(?:\\s*\(separator))?", " "),
            ("\\(\\s*\\)|\\[\\s*\\]", ""),
            ("[ \\t]{2,}", " "),
            ("^(?:\\s|\(separator))+|(?:\\s|\(separator))+$", ""),
        ]
        for (pattern, replacement) in steps {
            result = result.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
        }
        return result
    }

    /// Boş değerli yer tutucunun geçici işareti; özel değişkenlerden ayıklandığı için metinde bulunamaz.
    private static let missingMarker = "\u{0}"

    /// Fiyat ÷ dönemin ay karşılığı, ürünün para birimi ve mağaza yerel ayarıyla.
    static func pricePerMonth(product: StoreProduct, period: SubscriptionPeriodInfo) -> String {
        let months = period.monthsEquivalent
        guard months > 0, let currencyCode = product.currencyCode else { return "" }
        let monthly = product.price / months
        return monthly.formatted(.currency(code: currencyCode).locale(product.priceLocale))
    }

    /// Dönemi yerel dilde yazar: tek birimlik dönemde yalnız birim ("yıl", "month"), çok birimlide
    /// sayıyla birlikte ("3 ay", "6 months").
    static func localizedPeriod(_ period: SubscriptionPeriodInfo, locale: Locale) -> String {
        let text = localizedDuration(period, locale: locale)
        return period.value == 1 ? stripLeadingOne(text) : text
    }

    /// Süreyi sayısıyla birlikte yazar ("1 gün", "3 ay").
    static func localizedDuration(_ period: SubscriptionPeriodInfo, locale: Locale) -> String {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .full
        formatter.maximumUnitCount = 1
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        formatter.calendar = calendar

        var components = DateComponents()
        switch period.unit {
        case .day:
            formatter.allowedUnits = [.day]
            components.day = period.value
        case .week:
            formatter.allowedUnits = [.weekOfMonth]
            components.weekOfMonth = period.value
        case .month:
            formatter.allowedUnits = [.month]
            components.month = period.value
        case .year:
            formatter.allowedUnits = [.year]
            components.year = period.value
        }
        return formatter.string(from: components) ?? ""
    }

    /// "1 yıl" → "yıl". Sayı yazıyla ifade edilen dillerde (ör. Arapça) metin olduğu gibi kalır.
    static func stripLeadingOne(_ text: String) -> String {
        let separators: Set<Character> = [" ", "\u{00A0}", "\u{202F}"]
        guard text.first == "1", text.count > 2, let second = text.dropFirst().first, separators.contains(second) else {
            return text
        }
        return String(text.dropFirst(2))
    }
}

// MARK: - Renkler

/// `#RRGGBB` / `#RRGGBBAA` renginin sRGB bileşenleri (0–1).
struct PaywallColor: Sendable, Equatable {
    let red: Double
    let green: Double
    let blue: Double
    let alpha: Double

    init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    init?(hex: String) {
        guard hex.hasPrefix("#") else { return nil }
        let digits = hex.dropFirst()
        guard digits.count == 6 || digits.count == 8, let value = UInt64(digits, radix: 16) else { return nil }
        if digits.count == 6 {
            self.init(
                red: Double((value >> 16) & 0xFF) / 255,
                green: Double((value >> 8) & 0xFF) / 255,
                blue: Double(value & 0xFF) / 255
            )
        } else {
            self.init(
                red: Double((value >> 24) & 0xFF) / 255,
                green: Double((value >> 16) & 0xFF) / 255,
                blue: Double((value >> 8) & 0xFF) / 255,
                alpha: Double(value & 0xFF) / 255
            )
        }
    }
}

/// Çözülmüş renk düzeni. Geçersiz renk değeri siyah/beyaz yerine güvenli bir griye düşer.
struct PaywallResolvedPalette: Sendable, Equatable {
    let background: PaywallColor
    let surface: PaywallColor
    let text: PaywallColor
    let secondaryText: PaywallColor
    let accent: PaywallColor
    let onAccent: PaywallColor
    let border: PaywallColor

    init(_ palette: PaywallPalette) {
        let fallback = PaywallColor(red: 0.5, green: 0.5, blue: 0.5)
        background = PaywallColor(hex: palette.background) ?? fallback
        surface = PaywallColor(hex: palette.surface) ?? fallback
        text = PaywallColor(hex: palette.text) ?? fallback
        secondaryText = PaywallColor(hex: palette.secondaryText) ?? fallback
        accent = PaywallColor(hex: palette.accent) ?? fallback
        onAccent = PaywallColor(hex: palette.onAccent) ?? fallback
        border = PaywallColor(hex: palette.border) ?? fallback
    }
}
