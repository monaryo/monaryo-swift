import Foundation

/// App Store'dan başlatılan satın alma (StoreKit `PurchaseIntent`; iOS 16.4+ / macOS 14.4+).
///
/// Kullanıcı App Store ürün sayfasındaki tanıtılan bir uygulama içi ürüne ya da win-back teklifine dokunduğunda oluşur.
/// SDK varsayılan olarak satın almayı hemen tamamlar; `Monaryo.configure(purchaseIntentHandler:)` ile erteleyip
/// `Monaryo.purchase(intent:)` ile sonra başlatabilirsiniz.
public struct StorePurchaseIntent: Sendable, Identifiable {
    /// Satın alınmak istenen mağaza ürünü.
    public let storeProduct: StoreProduct
    /// App Store'un seçtirdiği win-back teklifinin kimliği (iOS 18+ / macOS 15+); yoksa `nil`. Satın almada uygulanır.
    public let winBackOfferIdentifier: String?

    /// Mağaza ürün kimliği.
    public var productIdentifier: String { storeProduct.productIdentifier }

    public var id: String { productIdentifier }

    init(storeProduct: StoreProduct, winBackOfferIdentifier: String? = nil) {
        self.storeProduct = storeProduct
        self.winBackOfferIdentifier = winBackOfferIdentifier
    }
}

/// App Store'dan başlatılan satın alma için uygulamanın kararı.
public enum PurchaseIntentDecision: Sendable, Hashable {
    /// SDK satın alma ekranını hemen açar, işlemi Monaryo'da doğrular ve tamamlar (varsayılan).
    case purchaseNow
    /// SDK bir şey yapmaz; uygulama uygun anda (ör. oturum açıldıktan ya da karşılama bittikten sonra)
    /// `Monaryo.purchase(intent:)` çağırır.
    case deferPurchase
}

/// App Store'dan başlatılan her satın alma için çağrılır; dönen karara göre SDK satın alır ya da uygulamaya bırakır.
public typealias PurchaseIntentHandler = @Sendable (StorePurchaseIntent) async -> PurchaseIntentDecision
