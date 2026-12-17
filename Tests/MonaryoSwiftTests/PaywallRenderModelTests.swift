import Foundation
import Testing
@testable import MonaryoSwift

@Suite("Paywall çizim modeli")
struct PaywallRenderModelTests {
    private func model(language: String? = "tr-TR", products: [StoreProduct] = PaywallFixtures.products) throws -> PaywallRenderModel {
        try PaywallRenderModel(offering: PaywallFixtures.offering(products: products), preferredLanguage: language)
    }

    // MARK: - Yerel ayar

    @Test("Yerel ayar seçimi: tam etiket → dil → defaultLocale", arguments: [
        ("pt-BR", "pt-BR"),
        ("pt-PT", "pt"),
        ("pt_BR", "pt-BR"),
        ("zh-Hant-TW", "zh-Hant"),
        ("en-GB", "en"),
        ("tr-TR", "tr"),
        ("de-DE", "tr"),
        ("AR-sa", "ar"),
    ])
    func selectsLocale(preferred: String, expected: String) {
        let available: Set<String> = ["tr", "en", "ar", "pt", "pt-BR", "zh-Hant"]
        #expect(PaywallRenderModel.selectLocale(preferred: preferred, available: available, defaultLocale: "tr") == expected)
    }

    @Test("Cihaz dili bilinmiyorsa defaultLocale seçilir")
    func selectsDefaultWhenUnknown() {
        #expect(PaywallRenderModel.selectLocale(preferred: nil, available: ["tr", "en"], defaultLocale: "tr") == "tr")
    }

    @Test("Seçilen yerel ayarda eksik anahtar defaultLocale'den alınır")
    func fallsBackPerKey() throws {
        let arabic = try model(language: "ar-SA")
        #expect(arabic.localeTag == "ar")
        #expect(arabic.string("title") == "انتقل إلى بريميوم")
        // "heroAlt" ve "footnote" Arapçada yok: Türkçe (defaultLocale) metin kullanılır.
        #expect(arabic.string("heroAlt") == "Premium özelliklerini gösteren görsel")
        #expect(arabic.string("footnote").hasPrefix("Abonelik"))
        #expect(arabic.string("olmayan") == "")

        let english = try model(language: "en-US")
        #expect(english.localeTag == "en")
        #expect(english.string("close") == "Close")
    }

    // MARK: - Yazı yönü ve renk

    @Test("RTL dilleri sağdan sola çizilir", arguments: ["ar", "fa", "he", "ur", "ps", "sd", "yi", "dv", "ug", "ar-EG"])
    func rightToLeftLanguages(tag: String) {
        #expect(PaywallRenderModel.isRightToLeft(tag))
    }

    @Test("Diğer diller soldan sağa çizilir", arguments: ["tr", "en", "pt-BR", "zh-Hant", "de"])
    func leftToRightLanguages(tag: String) {
        #expect(!PaywallRenderModel.isRightToLeft(tag))
    }

    @Test("Seçilen yerel ayar RTL ise model RTL olur")
    func modelDirection() throws {
        #expect(try model(language: "ar").isRightToLeft)
        #expect(try !model(language: "tr").isRightToLeft)
    }

    @Test("Koyu temada theme.dark, açık temada theme.light kullanılır")
    func selectsPalette() throws {
        let model = try model()
        #expect(model.palette(isDark: false).background == PaywallColor(red: 1, green: 1, blue: 1))
        #expect(model.palette(isDark: false).accent == PaywallColor(hex: "#4268EA"))
        #expect(model.palette(isDark: true).background == PaywallColor(hex: "#0B1220"))
        #expect(model.palette(isDark: true).accent == PaywallColor(hex: "#6B8BFF"))
        #expect(model.cornerRadius == 12)
    }

    @Test("Onaltılık renkler çözülür; geçersiz değerler reddedilir")
    func parsesHexColors() throws {
        let color = try #require(PaywallColor(hex: "#FF000080"))
        #expect(color.red == 1)
        #expect(color.green == 0)
        #expect(abs(color.alpha - 128.0 / 255.0) < 0.0001)
        #expect(PaywallColor(hex: "FF0000") == nil)
        #expect(PaywallColor(hex: "#FF00") == nil)
        #expect(PaywallColor(hex: "#GG0000") == nil)
    }

    // MARK: - Yer tutucular

    @Test("Yer tutucular StoreKit ürününden yerelleştirilerek doldurulur")
    func fillsPlaceholders() throws {
        let model = try model(language: "tr-TR")
        let annual = try #require(model.option(for: "$annual"))
        #expect(annual.placeholders.price == "₺479,88")
        #expect(annual.placeholders.period == "yıl")
        #expect(annual.placeholders.pricePerMonth.contains("39,99"))
        #expect(annual.placeholders.trialDays == "7")
        #expect(annual.placeholders.productName == "Premium Yıllık")

        let template = "{{productName}}: {{price}} / {{period}} ({{pricePerMonth}}), {{trialDays}} gün"
        let filled = annual.placeholders.apply(to: template)
        #expect(filled.hasPrefix("Premium Yıllık: ₺479,88 / yıl ("))
        #expect(filled.hasSuffix("), 7 gün"))
        #expect(!filled.contains("{{"))

        let monthly = try #require(model.option(for: "$monthly"))
        #expect(monthly.placeholders.period == "ay")
        #expect(monthly.placeholders.trialDays == "")
        #expect(model.text("cta", packageID: "$monthly") == "₺59,99 / ay ile devam et")
    }

    @Test("Dönem adı seçilen paywall diline göre yazılır")
    func localizesPeriodByPaywallLocale() throws {
        let english = try model(language: "en")
        #expect(english.option(for: "$annual")?.placeholders.period == "year")
        #expect(english.option(for: "$monthly")?.placeholders.period == "month")
        let en = Locale(identifier: "en")
        #expect(PaywallPlaceholderValues.localizedPeriod(SubscriptionPeriodInfo(value: 3, unit: .month), locale: en) == "3 months")
        #expect(PaywallPlaceholderValues.localizedPeriod(SubscriptionPeriodInfo(value: 1, unit: .week), locale: en) == "week")
        #expect(PaywallPlaceholderValues.localizedPeriod(SubscriptionPeriodInfo(value: 2, unit: .day), locale: en) == "2 days")
    }

    @Test("Abonelik olmayan ürün: dönem ve aylık karşılık boş, fiyat satırı yalnız fiyat")
    func nonSubscriptionPlaceholders() {
        let product = StoreProduct(
            productIdentifier: "lifetime",
            localizedTitle: "Ömür boyu",
            localizedDescription: "",
            price: 999,
            localizedPriceString: "₺999,00",
            currencyCode: "TRY"
        )
        let values = PaywallPlaceholderValues(product: product, locale: Locale(identifier: "tr"))
        #expect(values.period == "")
        #expect(values.pricePerMonth == "")
        #expect(values.trialDays == "")
        let option = PaywallPackageOption(
            package: Package(identifier: "$lifetime", offeringIdentifier: "default", storeProduct: product),
            locale: Locale(identifier: "tr"),
            badgeKey: nil,
            showPricePerMonthSetting: true
        )
        #expect(option.priceLine == "₺999,00")
        #expect(option.pricePerMonthLine == nil)
    }

    @Test("Paket satırları fiyat, aylık karşılık ve rozet metnini içerir")
    func packageRows() throws {
        let model = try model(language: "tr")
        let annual = try #require(model.option(for: "$annual"))
        #expect(annual.title == "Premium Yıllık")
        #expect(annual.priceLine == "₺479,88 / yıl")
        let perMonth = try #require(annual.pricePerMonthLine)
        #expect(perMonth.contains("39,99"))
        #expect(perMonth.hasSuffix("/ ay"))
        #expect(model.badgeText(for: annual) == "En avantajlı")
        let label = model.accessibilityLabel(for: annual)
        #expect(label.hasPrefix("En avantajlı, Premium Yıllık, ₺479,88 / yıl"))

        // Aylık paket için aylık karşılık satırı gösterilmez ve rozet yoktur.
        let monthly = try #require(model.option(for: "$monthly"))
        #expect(monthly.pricePerMonthLine == nil)
        #expect(model.badgeText(for: monthly) == nil)
    }

    // MARK: - CTA

    @Test("Seçili pakette ücretsiz deneme varsa CTA trialTextKey metnini kullanır")
    func ctaUsesTrialText() throws {
        let model = try model(language: "tr")
        #expect(model.ctaText(packageID: "$annual") == "7 gün ücretsiz dene")
        #expect(model.ctaText(packageID: "$monthly") == "₺59,99 / ay ile devam et")
        #expect(try self.model(language: "en").ctaText(packageID: "$annual") == "Start 7-day free trial")
    }

    @Test("Kullanıcı tanıtım teklifine uygun değilse (teklif yok) normal CTA metni kullanılır")
    func ctaWithoutEligibleTrial() throws {
        let annual = StoreProduct(
            productIdentifier: "com.acme.premium.annual",
            localizedTitle: "Premium Yıllık",
            localizedDescription: "",
            price: Decimal(string: "479.88")!,
            localizedPriceString: "₺479,88",
            currencyCode: "TRY",
            subscriptionPeriod: SubscriptionPeriodInfo(value: 1, unit: .year),
            priceLocale: Locale(identifier: "tr_TR")
        )
        let model = try model(language: "tr", products: [annual])
        #expect(model.ctaText(packageID: "$annual") == "₺479,88 / yıl ile devam et")
    }

    // MARK: - Paketler

    @Test("Mağazada olmayan paket atlanır, sıra belgedeki gibidir")
    func skipsMissingPackages() throws {
        let model = try model(products: [PaywallFixtures.monthlyProduct])
        #expect(model.packageOptions.map(\.id) == ["$monthly"])
        // Varsayılan paket ($annual) mağazada yok: ilk kalan paket seçilir.
        #expect(model.defaultPackageID == "$monthly")
        #expect(model.ctaText(packageID: nil) == "₺59,99 / ay ile devam et")
    }

    @Test("Varsayılan paket mağazadaysa o seçilir")
    func selectsDefaultPackage() throws {
        let model = try model()
        #expect(model.packageOptions.map(\.id) == ["$annual", "$monthly"])
        #expect(model.defaultPackageID == "$annual")
    }

    @Test("Hiç paket kalmazsa paywall çizilmez ve hata döner")
    func failsWithoutPackages() {
        do {
            _ = try model(products: [])
            Issue.record("Hata bekleniyordu")
        } catch let error as MonaryoError {
            #expect(error.code == "paywall_unavailable")
        } catch {
            Issue.record("Beklenmeyen hata: \(error)")
        }
    }

    @Test("Teklifte paywall yoksa ya da şema desteklenmiyorsa model oluşmaz")
    func failsWithoutSupportedPaywall() throws {
        let plain = Offering(identifier: "default", serverDescription: "", metadata: [:], availablePackages: [])
        #expect(throws: MonaryoError.self) { try PaywallRenderModel(offering: plain, preferredLanguage: nil) }
        #expect(throws: MonaryoError.self) { try plain.validatePaywall() }

        let newer = try PaywallFixtures.offering(document: PaywallFixtures.documentJSON(schemaVersion: 2))
        #expect(throws: MonaryoError.unsupportedPaywallSchema(version: 2)) {
            try PaywallRenderModel(offering: newer, preferredLanguage: "tr")
        }
        try PaywallFixtures.offering().validatePaywall()
    }

    @Test("Bileşenler belge sırasıyla korunur; özellik simgeleri SF Symbols adına eşlenir")
    func componentsAndSymbols() throws {
        let model = try model()
        #expect(model.components.count == 7)
        #expect(model.termsURL?.absoluteString == "https://monaryo.com/legal/terms")
        #expect(model.privacyURL?.absoluteString == "https://monaryo.com/legal/privacy")
        for icon in PaywallFeatureItem.Icon.allCases {
            #expect(!PaywallRenderModel.symbolName(for: icon).isEmpty)
        }
        #expect(PaywallRenderModel.symbolName(for: .sparkle) == "sparkles")
    }

    @Test("Değeri boş yer tutucu ayracıyla birlikte kaldırılır (fiyatsız ürün, ör. Test Store)")
    func emptyPlaceholdersAreRemovedWithSeparators() {
        let noPrice = PaywallPlaceholderValues(price: "", period: "yıl", pricePerMonth: "", trialDays: "", productName: "Pro")
        #expect(noPrice.apply(to: "{{price}} / {{period}} ile devam et") == "yıl ile devam et")
        #expect(noPrice.apply(to: "Continue for {{price}} / {{period}}") == "Continue for yıl")
        #expect(noPrice.apply(to: "Sadece {{productName}} ({{pricePerMonth}})") == "Sadece Pro")
        let none = PaywallPlaceholderValues(price: "", period: "", pricePerMonth: "", trialDays: "", productName: "")
        #expect(none.apply(to: "{{price}} / {{period}} ile devam et") == "ile devam et")
        let middle = PaywallPlaceholderValues(price: "A", period: "B", pricePerMonth: "", trialDays: "", productName: "")
        #expect(middle.apply(to: "{{price}} · {{pricePerMonth}} · {{period}}") == "A · B")
        #expect(middle.apply(to: "{{price}} / {{period}} {{bilinmeyen}}") == "A / B {{bilinmeyen}}")
    }
}
