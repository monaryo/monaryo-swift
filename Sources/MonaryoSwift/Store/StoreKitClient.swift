import Foundation

/// StoreKit'in cihazda doğruladığı işlemin geçici hak için okunan alanları (sözleşme 7.7).
struct StoreTransactionDetails: Sendable, Equatable {
    enum Environment: String, Sendable {
        case production
        case sandbox
        /// Xcode'un yerel StoreKit testi; sunucu da kabul etmez.
        case xcode
        case unknown
    }

    var environment: Environment
    var isConsumable = false
    var purchasedAt: Date
    var expiresAt: Date?
    var revokedAt: Date?
    var isUpgraded = false
    var appAccountToken: UUID?
}

/// Mağazadan gelen bir işlemin SDK içindeki soyut gösterimi.
struct StoreTransaction: Sendable {
    /// Mağaza işlem kimliği; `Idempotency-Key` olarak gönderilir.
    let id: String
    let productID: String
    /// StoreKit 2 `jwsRepresentation`.
    let jwsRepresentation: String
    /// Yalnız StoreKit doğrulaması `verified` ise bulunur.
    var verifiedDetails: StoreTransactionDetails?
    /// İşlemi mağazada tamamlar (`Transaction.finish()`).
    let finish: @Sendable () async -> Void
}

/// Mağaza satın alma akışının sonucu.
enum StorePurchaseOutcome: Sendable {
    case success(StoreTransaction)
    case userCancelled
    case pending
}

/// Satın alma seçenekleri: hesap jetonu ve (varsa) teklif.
struct StorePurchaseOptions: Sendable, Equatable {
    enum Offer: Sendable, Equatable {
        /// Apple promosyon teklifi; Monaryo'nun ürettiği imzayla (sözleşme 3.8.2).
        case promotional(PromotionalOfferSignature)
        /// Apple win-back teklifi (StoreKit `winBackOffers` içindeki kimlik).
        case winBack(offerID: String)
    }

    /// StoreKit `.appAccountToken`: `appUserID`'den türetilir (sözleşme 7.6); promosyon imzasındaki değerle aynı olmalıdır.
    var appAccountToken: UUID?
    var offer: Offer?

    static let none = StorePurchaseOptions(appAccountToken: nil, offer: nil)
}

/// Mağaza katmanı soyutlaması. Gerçek uygulama StoreKit 2'dir; testler sahte bir uygulama kullanır.
protocol StoreKitClient: Sendable {
    /// Verilen kimliklerdeki ürünleri yerel fiyatlarıyla getirir. Bulunamayanlar sonuçta yer almaz.
    func products(for identifiers: Set<String>) async throws -> [StoreProduct]
    /// Satın alma akışını başlatır. İşlemi tamamlamaz (`finish` çağrılmaz).
    func purchase(_ product: StoreProduct, options: StorePurchaseOptions) async throws -> StorePurchaseOutcome
    /// Ürünün cihazdaki son işleminin kimliği (`Transaction.latest(for:)`); iade isteği için.
    func latestTransactionID(for productID: String) async -> UInt64?
    /// Kimliği verilen işlemi cihazdaki StoreKit geçmişinde arar; kimlikle bulunamazsa ürünün son işlemini döndürür.
    func transaction(id: String, productID: String?) async -> StoreTransaction?
    /// Cihazdaki tüm geçerli işlemler (`Transaction.currentEntitlements`).
    func currentEntitlements() async -> [StoreTransaction]
    /// Uygulama açıkken gelen işlemler (`Transaction.updates`).
    func transactionUpdates() -> AsyncStream<StoreTransaction>
    /// Mağazada henüz bitirilmemiş işlemler (`Transaction.unfinished`).
    func unfinishedTransactions() async -> [StoreTransaction]
    /// App Store'dan başlatılan satın almalar (`PurchaseIntent.intents`); desteklenmeyen sistemlerde boş akış.
    func purchaseIntents() -> AsyncStream<StorePurchaseIntent>
    /// Cihazdaki işlemleri App Store ile eşitler (`AppStore.sync()`); kullanıcıdan hesap parolası istenebilir.
    func syncWithAppStore() async throws
}

extension StoreKitClient {
    /// Teklifsiz satın alma.
    func purchase(_ product: StoreProduct) async throws -> StorePurchaseOutcome {
        try await purchase(product, options: .none)
    }
}
