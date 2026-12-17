import Foundation
import StoreKit

/// Mağazadaki bir ürünün yerel fiyat bilgisiyle özeti.
///
/// Gerçek uygulamada her zaman bir StoreKit `Product` değerinden üretilir; birim testlerinde
/// StoreKit olmadan da oluşturulabilir.
public struct StoreProduct: Sendable {
    public let productIdentifier: String
    public let localizedTitle: String
    public let localizedDescription: String
    /// Yerel para birimindeki fiyat.
    public let price: Decimal
    /// Kullanıcıya gösterilecek biçimlendirilmiş fiyat (ör. "₺599,99").
    public let localizedPriceString: String
    /// ISO 4217 para birimi kodu.
    public let currencyCode: String?
    /// StoreKit 2 ürünü.
    public let product: Product?
    /// Abonelik dönemi; abonelik olmayan ürünlerde `nil`.
    public let subscriptionPeriod: SubscriptionPeriodInfo?
    /// Kullanıcının yararlanabileceği tanıtım teklifi (ücretsiz deneme vb.); yoksa ya da kullanıcı uygun değilse `nil`.
    public let introductoryOffer: IntroductoryOfferInfo?
    /// Fiyatın biçimlendirildiği yerel ayar (mağaza hesabının bölgesi).
    public let priceLocale: Locale
    /// Monaryo Test Store ürünü mü (`useTestStore`, sözleşme 3.9)? Test Store ürünlerinin fiyatı yoktur:
    /// `price` 0, `localizedPriceString` boş, `currencyCode` `nil`'dir; başlık ürün kimliğidir.
    public let isTestStoreProduct: Bool

    /// Ürünün mağaza fiyatı var mı? Test Store ürünlerinde `false`.
    public var hasPrice: Bool { !isTestStoreProduct }

    /// Fiyat × 1.000.000 (sözleşmedeki `priceMicros`).
    public var priceMicros: Int64 {
        var value = price * Decimal(1_000_000)
        var rounded = Decimal()
        NSDecimalRound(&rounded, &value, 0, .plain)
        return NSDecimalNumber(decimal: rounded).int64Value
    }

    /// StoreKit `Product` değerinden üretir. Tanıtım teklifine uygunluk bilinmediği için teklif varsa
    /// kullanıcının uygun olduğu varsayılır; SDK ürünleri kendisi getirirken uygunluğu StoreKit'e sorar.
    public init(product: Product) {
        self.init(product: product, isEligibleForIntroOffer: true)
    }

    /// StoreKit `Product` değerinden, tanıtım teklifi uygunluğu bilinerek üretir.
    init(product: Product, isEligibleForIntroOffer: Bool) {
        self.productIdentifier = product.id
        self.localizedTitle = product.displayName
        self.localizedDescription = product.description
        self.price = product.price
        self.localizedPriceString = product.displayPrice
        self.currencyCode = product.priceFormatStyle.currencyCode
        self.product = product
        self.priceLocale = product.priceFormatStyle.locale
        self.isTestStoreProduct = false
        self.subscriptionPeriod = product.subscription.flatMap { SubscriptionPeriodInfo($0.subscriptionPeriod) }
        if isEligibleForIntroOffer, let offer = product.subscription?.introductoryOffer {
            self.introductoryOffer = IntroductoryOfferInfo(offer)
        } else {
            self.introductoryOffer = nil
        }
    }

    /// StoreKit dışı mağaza katmanları (ör. test çiftleri) için.
    init(
        productIdentifier: String,
        localizedTitle: String,
        localizedDescription: String,
        price: Decimal,
        localizedPriceString: String,
        currencyCode: String?,
        subscriptionPeriod: SubscriptionPeriodInfo? = nil,
        introductoryOffer: IntroductoryOfferInfo? = nil,
        priceLocale: Locale = Locale(identifier: "en_US")
    ) {
        self.productIdentifier = productIdentifier
        self.localizedTitle = localizedTitle
        self.localizedDescription = localizedDescription
        self.price = price
        self.localizedPriceString = localizedPriceString
        self.currencyCode = currencyCode
        self.product = nil
        self.subscriptionPeriod = subscriptionPeriod
        self.introductoryOffer = introductoryOffer
        self.priceLocale = priceLocale
        self.isTestStoreProduct = false
    }

    /// Fiyatsız Test Store ürünü (sözleşme 3.9).
    private init(testStoreProductIdentifier productIdentifier: String, subscriptionPeriod: SubscriptionPeriodInfo?) {
        self.productIdentifier = productIdentifier
        self.localizedTitle = productIdentifier
        self.localizedDescription = ""
        self.price = 0
        self.localizedPriceString = ""
        self.currencyCode = nil
        self.product = nil
        self.subscriptionPeriod = subscriptionPeriod
        self.introductoryOffer = nil
        self.priceLocale = Locale(identifier: "en_US_POSIX")
        self.isTestStoreProduct = true
    }

    /// Paket kimliğinden dönemi türetilen Test Store ürünü.
    static func testStore(productIdentifier: String, packageIdentifier: String) -> StoreProduct {
        StoreProduct(
            testStoreProductIdentifier: productIdentifier,
            subscriptionPeriod: TestStore.period(forPackage: packageIdentifier).flatMap(TestStore.periodInfo)
        )
    }
}

/// Test Store yardımcıları (sözleşme 3.9; Unity `ManagedPlatform` ile aynı kurallar).
enum TestStore {
    /// Hazır paket kimliğinden ISO 8601 abonelik dönemi; ömür boyu ve özel paketlerde `nil` (sunucu varsayılanı).
    static func period(forPackage identifier: String) -> String? {
        switch identifier {
        case "$annual": return "P1Y"
        case "$six_month": return "P6M"
        case "$three_month": return "P3M"
        case "$two_month": return "P2M"
        case "$monthly": return "P1M"
        case "$weekly": return "P1W"
        default: return nil
        }
    }

    /// Test Store ürün kimliği: Apple kimliği, yoksa Google kimliğinin `:` öncesi.
    static func productIdentifier(platformProductIds: [String: String]) -> String? {
        if let apple = platformProductIds["apple"], !apple.isEmpty { return apple }
        guard let google = platformProductIds["google"], !google.isEmpty else { return nil }
        if let separator = google.firstIndex(of: ":"), separator != google.startIndex {
            return String(google[..<separator])
        }
        return google
    }

    static func periodInfo(_ period: String) -> SubscriptionPeriodInfo? {
        guard period.hasPrefix("P"), let unitCharacter = period.last, let value = Int(period.dropFirst().dropLast()) else {
            return nil
        }
        switch unitCharacter {
        case "D": return SubscriptionPeriodInfo(value: value, unit: .day)
        case "W": return SubscriptionPeriodInfo(value: value, unit: .week)
        case "M": return SubscriptionPeriodInfo(value: value, unit: .month)
        case "Y": return SubscriptionPeriodInfo(value: value, unit: .year)
        default: return nil
        }
    }
}

/// Abonelik ya da teklif dönemi (ör. 1 yıl, 3 ay).
public struct SubscriptionPeriodInfo: Sendable, Hashable {
    public enum Unit: String, Sendable, Hashable {
        case day
        case week
        case month
        case year
    }

    public let value: Int
    public let unit: Unit

    public init(value: Int, unit: Unit) {
        self.value = value
        self.unit = unit
    }

    init?(_ period: Product.SubscriptionPeriod) {
        let unit: Unit
        switch period.unit {
        case .day: unit = .day
        case .week: unit = .week
        case .month: unit = .month
        case .year: unit = .year
        @unknown default: return nil
        }
        self.init(value: period.value, unit: unit)
    }

    /// Yaklaşık gün sayısı (deneme süresi için): ay 30, yıl 365 gün sayılır.
    public var approximateDays: Int {
        switch unit {
        case .day: return value
        case .week: return value * 7
        case .month: return value * 30
        case .year: return value * 365
        }
    }

    /// Dönemin ay karşılığı (aylık fiyat hesabı için): hafta 12/52, gün 12/365 ay sayılır.
    public var monthsEquivalent: Decimal {
        switch unit {
        case .day: return Decimal(value) * 12 / 365
        case .week: return Decimal(value) * 12 / 52
        case .month: return Decimal(value)
        case .year: return Decimal(value) * 12
        }
    }
}

/// Aboneliğin tanıtım teklifi.
public struct IntroductoryOfferInfo: Sendable, Hashable {
    public enum PaymentMode: String, Sendable, Hashable {
        /// Ücretsiz deneme.
        case freeTrial
        /// Her dönem indirimli ödeme.
        case payAsYouGo
        /// Peşin indirimli ödeme.
        case payUpFront
    }

    public let paymentMode: PaymentMode
    /// Tek teklif döneminin uzunluğu.
    public let period: SubscriptionPeriodInfo
    /// Teklif döneminin kaç kez uygulanacağı.
    public let periodCount: Int
    /// Teklif fiyatı (StoreKit `displayPrice`).
    public let localizedPriceString: String

    public init(paymentMode: PaymentMode, period: SubscriptionPeriodInfo, periodCount: Int = 1, localizedPriceString: String) {
        self.paymentMode = paymentMode
        self.period = period
        self.periodCount = max(1, periodCount)
        self.localizedPriceString = localizedPriceString
    }

    init?(_ offer: Product.SubscriptionOffer) {
        let mode: PaymentMode
        switch offer.paymentMode {
        case .freeTrial: mode = .freeTrial
        case .payAsYouGo: mode = .payAsYouGo
        case .payUpFront: mode = .payUpFront
        default: return nil
        }
        guard let period = SubscriptionPeriodInfo(offer.period) else { return nil }
        self.init(paymentMode: mode, period: period, periodCount: offer.periodCount, localizedPriceString: offer.displayPrice)
    }

    /// Ücretsiz denemenin toplam gün sayısı; deneme değilse `nil`.
    public var trialDays: Int? {
        guard paymentMode == .freeTrial else { return nil }
        return period.approximateDays * periodCount
    }
}

/// `purchase(package:)` sonucu.
public struct PurchaseResult: Sendable {
    /// Monaryo'nun doğruladıktan sonra döndürdüğü güncel abone bilgisi.
    public let customerInfo: CustomerInfo
    public let productIdentifier: String
    public let transactionIdentifier: String
}

/// `logIn(_:)` sonucu.
public struct LogInResult: Sendable {
    public let customerInfo: CustomerInfo
    /// `true` ise bu kimlikle yeni bir abone oluşturuldu.
    public let created: Bool
}
