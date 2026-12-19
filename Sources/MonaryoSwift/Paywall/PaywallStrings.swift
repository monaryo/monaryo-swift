import Foundation

/// SDK'nın kendi ürettiği paywall metinleri: video düğmesinin etiketleri ve belgede bulunmayan hata iletileri. Seçilen paywall
/// yerel ayarının (paywall çizilemediyse cihazın) diliyle eşleşir, tabloda olmayan dil İngilizceye düşer.
struct PaywallStrings: Sendable, Equatable {
    let playVideo: String
    let pauseVideo: String
    let close: String
    /// Paywall çizilemediğinde gösterilen ileti.
    let unavailable: String
    let purchaseFailed: String
    let restoreFailed: String
    let paymentPending: String
    let networkError: String
    let purchasesNotAllowed: String
    let productUnavailable: String

    static func forLocale(_ localeTag: String?) -> PaywallStrings {
        table[SDKLanguage.match(localeTag) ?? SDKLanguage.fallback]!
    }

    /// Hatanın kullanıcıya gösterilecek açıklaması; özel bir karşılığı yoksa `fallback`. Geliştiriciye yönelik ayrıntı
    /// (`MonaryoError.errorDescription`) ekrana yazılmaz.
    func message(for error: any Error, fallback: String) -> String {
        guard let error = error as? MonaryoError else { return fallback }
        if case .network = error { return networkError }
        switch error.failureReason {
        case MonaryoError.FailureReason.pending: return paymentPending
        case MonaryoError.FailureReason.networkError: return networkError
        case MonaryoError.FailureReason.billingUnavailable: return purchasesNotAllowed
        case MonaryoError.FailureReason.productNotAvailable: return productUnavailable
        default: return fallback
        }
    }
}
