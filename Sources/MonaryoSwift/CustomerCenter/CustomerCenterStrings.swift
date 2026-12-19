import Foundation

/// Customer Center ekranının seçenekleri.
///
/// ```swift
/// CustomerCenterView(options: CustomerCenterOptions(supportEmail: "destek@ornek.com"))
/// ```
public struct CustomerCenterOptions: Sendable, Equatable {
    /// Destek e-posta adresi. Verilirse "Destekle iletişime geç" satırı `mailto:` bağlantısı açar; konu satırında
    /// geçerli `appUserID` bulunur. `supportURL`'den önceliklidir.
    public var supportEmail: String?
    /// Destek sayfası adresi; e-posta verilmemişse kullanılır. İkisi de yoksa destek satırı gizlenir.
    public var supportURL: URL?
    /// Metin dili (ör. `de` ya da `pt-BR`). Verilmezse cihaz dili kullanılır; SDK'da metni olmayan dil İngilizceye düşer.
    public var localeOverride: String?
    /// Metin geçersiz kılmaları: anahtar → metin (bkz. `CustomerCenterOptions.stringKeys`). Seçilen dildeki
    /// SDK metninin yerine kullanılır.
    public var strings: [String: String]

    public init(
        supportEmail: String? = nil,
        supportURL: URL? = nil,
        localeOverride: String? = nil,
        strings: [String: String] = [:]
    ) {
        self.supportEmail = supportEmail
        self.supportURL = supportURL
        self.localeOverride = localeOverride
        self.strings = strings
    }

    /// Geçersiz kılınabilen metin anahtarları.
    public static var stringKeys: [String] {
        CustomerCenterStrings.english.keys.sorted()
    }
}

/// Customer Center'ın SDK içi metinleri (`SDKLanguage.supported`). Türkçe ve İngilizce buradadır, öteki diller
/// `CustomerCenterTranslations.swift` içinde üretilir. `{{date}}` ve `{{appUserId}}` yer tutucudur.
struct CustomerCenterStrings: Sendable, Equatable {
    static let supportedLanguages = SDKLanguage.supported
    static let fallbackLanguage = SDKLanguage.fallback

    static let english: [String: String] = [
        "title": "Subscriptions",
        "section.purchases": "Your purchases",
        "section.actions": "Manage",
        "loading": "Loading…",
        "empty.title": "No active subscription",
        "empty.message": "Your purchases will appear here. If you bought a subscription before, restore your purchases.",
        "error.title": "Couldn't load your subscriptions",
        "error.message": "Check your connection and try again.",
        "error.retry": "Try again",
        "status.active": "Active",
        "status.in_grace_period": "Payment issue (grace period)",
        "status.in_billing_retry": "Payment issue",
        "status.paused": "Paused",
        "status.expired": "Expired",
        "status.revoked": "Revoked",
        "status.unknown": "Unknown",
        "status.lifetime": "Lifetime",
        "date.renews": "Renews on {{date}}",
        "date.expires": "Expires on {{date}}",
        "date.expired": "Expired on {{date}}",
        "store.apple": "App Store",
        "store.google": "Google Play",
        "store.amazon": "Amazon Appstore",
        "store.stripe": "Web",
        "store.paddle": "Web",
        "store.iyzico": "Web",
        "store.test": "Test Store",
        "store.unknown": "Other store",
        "badge.sandbox": "Sandbox",
        "badge.test": "Test",
        "manage.web_notice": "This subscription was purchased on the web. To cancel it or change your card, use your account on the website or contact support.",
        "action.manage": "Manage subscription",
        "action.restore": "Restore purchases",
        "action.refund": "Request a refund",
        "action.support": "Contact support",
        "action.close": "Close",
        "action.ok": "OK",
        "restore.success": "Your purchases have been restored.",
        "restore.none": "No purchases to restore were found.",
        "restore.failed": "Your purchases couldn't be restored. Please try again.",
        "refund.success": "Your refund request has been sent to Apple.",
        "refund.failed": "The refund request couldn't be started.",
        "refund.unavailable": "No App Store transaction was found for this purchase.",
        "manage.failed": "The subscription management page couldn't be opened.",
        "support.subject": "Support request ({{appUserId}})",
        "action.cancel": "Cancel subscription",
        "flow.cancel.title": "Why do you want to cancel?",
        "flow.refund.title": "Why do you want a refund?",
        "flow.cancel.continue": "Continue to cancel",
        "flow.refund.continue": "Continue to refund",
        "flow.back": "Back",
        "flow.next": "Next",
        "flow.comment": "Anything to add? (optional)",
        "flow.offer.applied": "The offer has been applied to your subscription.",
        "flow.offer.pending": "The purchase is waiting for approval.",
        "flow.offer.failed": "The offer couldn't be applied. You can try again or continue.",
        "flow.plan.changed": "Your plan change has been received.",
        "flow.access.granted": "Extra access has been added to your account.",
        "reason.cancel.too_expensive": "Too expensive",
        "reason.cancel.not_using": "I don't use it enough",
        "reason.cancel.missing_features": "Missing a feature I need",
        "reason.cancel.technical_issues": "Technical issues",
        "reason.cancel.found_alternative": "Found another app",
        "reason.cancel.temporary": "I only needed it for a while",
        "reason.cancel.other": "Another reason",
        "reason.refund.accidental_purchase": "I bought it by accident",
        "reason.refund.not_as_expected": "Not what I expected",
        "reason.refund.technical_issues": "Technical issues",
        "reason.refund.forgot_to_cancel": "I forgot to cancel",
        "reason.refund.other": "Another reason",
        "offer.promotional.title": "We have an offer for you",
        "offer.promotional.message": "You can keep your subscription at a discounted price.",
        "offer.promotional.button": "Use offer",
        "offer.win_back.title": "Welcome back",
        "offer.win_back.message": "You can restart your subscription at a discounted price.",
        "offer.win_back.button": "Use offer",
        "offer.google_offer.title": "We have an offer for you",
        "offer.google_offer.message": "You can keep your subscription at a discounted price.",
        "offer.google_offer.button": "Use offer",
        "offer.pause.title": "Want to take a break?",
        "offer.pause.message": "You can pause your subscription for a while instead of cancelling.",
        "offer.pause.button": "Pause subscription",
        "offer.switch_plan.title": "There is a plan that may fit better",
        "offer.switch_plan.message": "You can switch to another plan instead of cancelling.",
        "offer.switch_plan.button": "Switch plan",
        "offer.support.title": "We can help",
        "offer.support.message": "Tell us what went wrong and we will do our best to fix it.",
        "offer.support.button": "Contact support",
        "offer.message.title": "Good to know",
        "offer.promotional_access.title": "Let us give you extra time",
        "offer.promotional_access.message": "You can get free extra access instead of a refund.",
        "offer.promotional_access.button": "Get extra time",
    ]

    static let turkish: [String: String] = [
        "title": "Abonelikler",
        "section.purchases": "Satın alımlarınız",
        "section.actions": "Yönet",
        "loading": "Yükleniyor…",
        "empty.title": "Etkin aboneliğiniz yok",
        "empty.message": "Satın aldıklarınız burada görünür. Daha önce abone olduysanız satın alımlarınızı geri yükleyin.",
        "error.title": "Abonelik bilgileri yüklenemedi",
        "error.message": "Bağlantınızı kontrol edip yeniden deneyin.",
        "error.retry": "Yeniden dene",
        "status.active": "Etkin",
        "status.in_grace_period": "Ödeme sorunu (ek süre)",
        "status.in_billing_retry": "Ödeme alınamadı",
        "status.paused": "Duraklatıldı",
        "status.expired": "Sona erdi",
        "status.revoked": "İptal edildi",
        "status.unknown": "Bilinmiyor",
        "status.lifetime": "Ömür boyu",
        "date.renews": "{{date}} tarihinde yenilenir",
        "date.expires": "{{date}} tarihinde sona erer",
        "date.expired": "{{date}} tarihinde sona erdi",
        "store.apple": "App Store",
        "store.google": "Google Play",
        "store.amazon": "Amazon Appstore",
        "store.stripe": "Web",
        "store.paddle": "Web",
        "store.iyzico": "Web",
        "store.test": "Test Store",
        "store.unknown": "Diğer mağaza",
        "badge.sandbox": "Sandbox",
        "badge.test": "Test",
        "manage.web_notice": "Bu abonelik web üzerinden satın alındı. İptal etmek ya da kartınızı değiştirmek için web sitesindeki hesabınızı kullanın veya destekle iletişime geçin.",
        "action.manage": "Aboneliği yönet",
        "action.restore": "Satın alımları geri yükle",
        "action.refund": "İade iste",
        "action.support": "Destekle iletişime geç",
        "action.close": "Kapat",
        "action.ok": "Tamam",
        "restore.success": "Satın alımlarınız geri yüklendi.",
        "restore.none": "Geri yüklenecek satın alım bulunamadı.",
        "restore.failed": "Satın alımlar geri yüklenemedi. Lütfen yeniden deneyin.",
        "refund.success": "İade isteğiniz Apple'a iletildi.",
        "refund.failed": "İade isteği başlatılamadı.",
        "refund.unavailable": "Bu satın alım için App Store işlemi bulunamadı.",
        "manage.failed": "Abonelik yönetimi sayfası açılamadı.",
        "support.subject": "Destek talebi ({{appUserId}})",
        "action.cancel": "Aboneliği iptal et",
        "flow.cancel.title": "Neden iptal etmek istiyorsunuz?",
        "flow.refund.title": "Neden iade istiyorsunuz?",
        "flow.cancel.continue": "İptal etmeye devam et",
        "flow.refund.continue": "İade istemeye devam et",
        "flow.back": "Geri",
        "flow.next": "İleri",
        "flow.comment": "Eklemek istediğiniz bir şey var mı? (isteğe bağlı)",
        "flow.offer.applied": "Teklif aboneliğinize uygulandı.",
        "flow.offer.pending": "Satın alma onay bekliyor.",
        "flow.offer.failed": "Teklif uygulanamadı. Yeniden deneyebilir ya da devam edebilirsiniz.",
        "flow.plan.changed": "Plan değişikliğiniz alındı.",
        "flow.access.granted": "Hesabınıza ek süre tanımlandı.",
        "reason.cancel.too_expensive": "Çok pahalı",
        "reason.cancel.not_using": "Yeterince kullanmıyorum",
        "reason.cancel.missing_features": "Aradığım özellik yok",
        "reason.cancel.technical_issues": "Teknik sorun yaşıyorum",
        "reason.cancel.found_alternative": "Başka bir uygulama buldum",
        "reason.cancel.temporary": "Yalnız kısa süre lazımdı",
        "reason.cancel.other": "Başka bir neden",
        "reason.refund.accidental_purchase": "Yanlışlıkla satın aldım",
        "reason.refund.not_as_expected": "Beklediğim gibi değil",
        "reason.refund.technical_issues": "Teknik sorun yaşıyorum",
        "reason.refund.forgot_to_cancel": "İptal etmeyi unuttum",
        "reason.refund.other": "Başka bir neden",
        "offer.promotional.title": "Size özel bir teklifimiz var",
        "offer.promotional.message": "Aboneliğinize indirimli fiyatla devam edebilirsiniz.",
        "offer.promotional.button": "Teklifi kullan",
        "offer.win_back.title": "Tekrar hoş geldiniz",
        "offer.win_back.message": "Aboneliğinizi indirimli fiyatla yeniden başlatabilirsiniz.",
        "offer.win_back.button": "Teklifi kullan",
        "offer.google_offer.title": "Size özel bir teklifimiz var",
        "offer.google_offer.message": "Aboneliğinize indirimli fiyatla devam edebilirsiniz.",
        "offer.google_offer.button": "Teklifi kullan",
        "offer.pause.title": "Ara vermek ister misiniz?",
        "offer.pause.message": "Aboneliğinizi iptal etmek yerine bir süre duraklatabilirsiniz.",
        "offer.pause.button": "Duraklatmayı aç",
        "offer.switch_plan.title": "Daha uygun bir plan var",
        "offer.switch_plan.message": "İptal etmek yerine başka bir plana geçebilirsiniz.",
        "offer.switch_plan.button": "Planı değiştir",
        "offer.support.title": "Yardımcı olabiliriz",
        "offer.support.message": "Yaşadığınız sorunu bize yazın, çözmek için elimizden geleni yapalım.",
        "offer.support.button": "Desteğe yaz",
        "offer.message.title": "Bilmenizi isteriz",
        "offer.promotional_access.title": "Size ek süre verelim",
        "offer.promotional_access.message": "İade yerine ücretsiz ek erişim alabilirsiniz.",
        "offer.promotional_access.button": "Ek süreyi al",
    ]

    /// Seçilen dil (ör. `tr`).
    let language: String
    /// Metinlerin yazı yönü; istenen dil SDK'da yoksa `nil` (uygulamanın yönü korunur).
    let isRightToLeft: Bool?
    private let table: [String: String]
    private let overrides: [String: String]

    /// - Parameters:
    ///   - localeOverride: Seçeneklerdeki dil; verilmişse cihaz dilinden önceliklidir.
    ///   - preferredLanguage: Cihazın birincil dil etiketi (ör. `tr-TR`).
    ///   - overrides: Geliştiricinin metin geçersiz kılmaları.
    init(localeOverride: String?, preferredLanguage: String?, overrides: [String: String] = [:]) {
        let tag = localeOverride ?? preferredLanguage
        self.language = Self.resolveLanguage(tag)
        self.isRightToLeft = SDKLanguage.match(tag).map(PaywallRenderModel.isRightToLeft)
        self.table = Self.table(for: language)
        self.overrides = overrides
    }

    /// Etiketin SDK'daki dili (ör. `pt-BR` → `pt`); dil desteklenmiyorsa İngilizce.
    static func resolveLanguage(_ tag: String?) -> String {
        SDKLanguage.match(tag) ?? fallbackLanguage
    }

    /// Dilin SDK metinleri.
    static func table(for language: String) -> [String: String] {
        language == "tr" ? turkish : translation(for: language) ?? english
    }

    /// Anahtarın metni: geçersiz kılma → seçilen dil → İngilizce → anahtarın kendisi.
    func string(_ key: String) -> String {
        if let value = overrides[key] { return value }
        return table[key] ?? Self.english[key] ?? key
    }

    /// Yer tutucuları doldurulmuş metin.
    func string(_ key: String, replacing values: [String: String]) -> String {
        var text = string(key)
        for (name, value) in values {
            text = text.replacingOccurrences(of: "{{\(name)}}", with: value)
        }
        return text
    }

    /// SwiftUI ortamı ve tarih biçimi için yerel ayar.
    var locale: Locale {
        switch language {
        case "tr": return Locale(identifier: "tr_TR")
        case "en": return Locale(identifier: "en_US")
        default: return Locale(identifier: language)
        }
    }

    /// Tarihlerin biçimi: cihazın yerel ayarı metinlerle aynı dildeyse o (bölge ve takvim tercihi korunur), değilse
    /// metinlerin dili. Uygulama cihazın dilini içermediğinde `Locale.current` başka dilde olur.
    func dateLocale(current: Locale = .current) -> Locale {
        SDKLanguage.match(current.identifier) == language ? current : locale
    }
}
