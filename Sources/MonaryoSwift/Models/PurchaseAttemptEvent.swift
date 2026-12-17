import Foundation

/// Satın alma denemesi olay türleri (sözleşme 3.6.1). SDK bunları kendisi gönderir.
enum PurchaseAttemptEventType: String, Sendable {
    case purchaseCompleted = "purchase_completed"
    case purchaseCancelled = "purchase_cancelled"
    case purchasePending = "purchase_pending"
    case purchaseFailed = "purchase_failed"
    case restoreCompleted = "restore_completed"
    case restoreFailed = "restore_failed"
}

/// Paketin geldiği teklifin paywall bilgisi; satın alma denemesi olaylarına eklenir.
struct PaywallContext: Sendable, Equatable, Codable {
    let paywallId: String
    let paywallVersion: Int?
    let experimentId: String?
    let variant: String?
    /// Yalnız sunucunun döndürdüğü yerleşim.
    let placement: String?

    init(paywallId: String, paywallVersion: Int?, experimentId: String?, variant: String?, placement: String?) {
        self.paywallId = paywallId
        self.paywallVersion = paywallVersion
        self.experimentId = experimentId
        self.variant = variant
        self.placement = placement
    }

    init(_ paywall: PaywallInfo) {
        self.init(
            paywallId: paywall.id,
            paywallVersion: paywall.version,
            experimentId: paywall.experimentId,
            variant: paywall.variant,
            placement: paywall.placement
        )
    }
}

/// Satın almanın başladığı paket ve paywall; paywall dışı satın almada (ör. App Store'dan başlatılan) boştur.
struct PurchaseAttemptContext: Sendable, Equatable, Codable {
    var offeringId: String?
    var packageId: String?
    var paywall: PaywallContext?

    static let none = PurchaseAttemptContext()

    init(offeringId: String? = nil, packageId: String? = nil, paywall: PaywallContext? = nil) {
        self.offeringId = offeringId
        self.packageId = packageId
        self.paywall = paywall
    }

    init(package: Package) {
        self.init(offeringId: package.offeringIdentifier, packageId: package.identifier, paywall: package.paywallContext)
    }
}

/// Olaylardaki `store` değeri.
enum PurchaseAttemptStore {
    static let apple = "apple"
    static let test = "test"
}

/// Olaylardaki `errorCode` (sözleşme 3.6.1): mağaza hatasında 7.5'teki neden, öteki hatalarda SDK/sunucu kodu.
enum PurchaseAttemptErrorCode {
    /// Sözleşmedeki biçime uymayan ya da SDK dışı bir hatada gönderilen değer.
    static let fallback = "unknown_error"

    static func make(for error: any Error) -> String {
        guard let error = error as? MonaryoError else { return fallback }
        let code = error.failureReason ?? error.code
        return isValid(code) ? code : fallback
    }

    /// `^[a-z][a-z0-9_]{1,47}$`
    static func isValid(_ code: String) -> Bool {
        let scalars = Array(code.unicodeScalars)
        guard (2...48).contains(scalars.count), let first = scalars.first, ("a"..."z").contains(first) else { return false }
        return scalars.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "_" }
    }
}
