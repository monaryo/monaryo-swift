import Foundation

/// Satın almanın yapıldığı mağaza.
public enum Store: String, Sendable, Codable, Hashable {
    case apple
    case google
    /// Amazon Appstore (yalnız Android). iOS'ta Amazon'dan satın alınamaz; kullanıcının Android'deki aboneliği bu değerle gelir.
    case amazon
    /// Web ödemesi: Stripe (sözleşme 3.11).
    case stripe
    /// Web ödemesi: Paddle (sözleşme 3.11).
    case paddle
    /// Web ödemesi: iyzico (sözleşme 3.11).
    case iyzico
    /// Monaryo Test Store (sözleşme 3.9); her zaman sandbox.
    case test
    /// Sunucudan verilen promosyonel hak (sözleşme 4.2).
    case promotional
    /// SDK sürümünün tanımadığı bir değer.
    case unknown

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Store(rawValue: raw) ?? .unknown
    }

    /// Satın alma web ödeme sağlayıcısında mı yapıldı (sözleşme 3.11)?
    public var isWeb: Bool {
        switch self {
        case .stripe, .paddle, .iyzico: return true
        case .apple, .google, .amazon, .test, .promotional, .unknown: return false
        }
    }
}

/// Dönem tipi: normal, deneme ya da tanıtım fiyatı.
public enum PeriodType: String, Sendable, Codable, Hashable {
    case normal
    case trial
    case intro
    case unknown

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = PeriodType(rawValue: raw) ?? .unknown
    }
}

/// Aboneliğin sunucudaki durumu.
public enum SubscriptionStatus: String, Sendable, Codable, Hashable {
    case active
    case inGracePeriod = "in_grace_period"
    case inBillingRetry = "in_billing_retry"
    case paused
    case expired
    case revoked
    case unknown

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = SubscriptionStatus(rawValue: raw) ?? .unknown
    }
}

/// Bir hakkın (entitlement) durumu.
public struct EntitlementInfo: Sendable, Codable, Hashable {
    public let identifier: String
    /// Hak şu anda etkin mi? Sunucunun `requestedAt` anındaki hesaplamasıdır. Üç günden eski önbellek kaydında
    /// `expiresAt` geçmişse `false` olur.
    public internal(set) var isActive: Bool
    public let productID: String
    public let store: Store
    public let periodType: PeriodType
    public let purchasedAt: Date?
    public let expiresAt: Date?
    public let willRenew: Bool
    public let isSandbox: Bool
    public let billingIssueDetectedAt: Date?
    public let unsubscribeDetectedAt: Date?
    /// `true` ise satın almayı yalnız cihazdaki mağaza doğruladı, Monaryo sunucusu henüz onaylamadı (sözleşme 7.7). Erişim
    /// geçicidir ve en geç `expiresAt` anında biter; sunucuya ulaşılınca yerini sunucunun yanıtı alır.
    public let isProvisional: Bool

    enum CodingKeys: String, CodingKey {
        case identifier, isActive
        case productID = "productId"
        case store, periodType, purchasedAt, expiresAt, willRenew, isSandbox
        case billingIssueDetectedAt, unsubscribeDetectedAt, isProvisional
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        identifier = try c.decode(String.self, forKey: .identifier)
        isActive = try c.decode(Bool.self, forKey: .isActive)
        productID = try c.decode(String.self, forKey: .productID)
        store = try c.decodeIfPresent(Store.self, forKey: .store) ?? .unknown
        periodType = try c.decodeIfPresent(PeriodType.self, forKey: .periodType) ?? .normal
        purchasedAt = try c.decodeIfPresent(Date.self, forKey: .purchasedAt)
        expiresAt = try c.decodeIfPresent(Date.self, forKey: .expiresAt)
        willRenew = try c.decodeIfPresent(Bool.self, forKey: .willRenew) ?? false
        isSandbox = try c.decodeIfPresent(Bool.self, forKey: .isSandbox) ?? false
        billingIssueDetectedAt = try c.decodeIfPresent(Date.self, forKey: .billingIssueDetectedAt)
        unsubscribeDetectedAt = try c.decodeIfPresent(Date.self, forKey: .unsubscribeDetectedAt)
        isProvisional = try c.decodeIfPresent(Bool.self, forKey: .isProvisional) ?? false
    }

    /// Cihazda doğrulanan satın almanın geçici hakkı. Yenileme ve dönem bilgisi sunucudan gelene kadar bilinmez.
    init(provisional identifier: String, grant: ProvisionalGrant) {
        self.identifier = identifier
        isActive = true
        productID = grant.productId
        store = .apple
        periodType = .unknown
        purchasedAt = grant.purchasedAt
        expiresAt = grant.expiresAt
        willRenew = false
        isSandbox = grant.isSandbox
        billingIssueDetectedAt = nil
        unsubscribeDetectedAt = nil
        isProvisional = true
    }
}

/// Bir aboneliğin ayrıntıları.
public struct SubscriptionInfo: Sendable, Codable, Hashable {
    public let productID: String
    public let store: Store
    /// Sunucunun gönderdiği ham mağaza değeri (`apple`, `google`, `stripe`, `test` …). `store` bu SDK sürümünün
    /// tanımadığı değerlerde `.unknown` olur; ham değer burada korunur.
    public let storeIdentifier: String
    public let status: SubscriptionStatus
    public let periodType: PeriodType
    public let purchasedAt: Date?
    public let originalPurchasedAt: Date?
    public let expiresAt: Date?
    public let willRenew: Bool
    public let isSandbox: Bool
    /// Fiyat × 1.000.000.
    public let priceMicros: Int64?
    /// ISO 4217 para birimi.
    public let currency: String?

    enum CodingKeys: String, CodingKey {
        case productID = "productId"
        case store, status, periodType, purchasedAt, originalPurchasedAt, expiresAt
        case willRenew, isSandbox, priceMicros, currency
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        productID = try c.decode(String.self, forKey: .productID)
        storeIdentifier = try c.decodeIfPresent(String.self, forKey: .store) ?? Store.unknown.rawValue
        store = Store(rawValue: storeIdentifier) ?? .unknown
        status = try c.decodeIfPresent(SubscriptionStatus.self, forKey: .status) ?? .unknown
        periodType = try c.decodeIfPresent(PeriodType.self, forKey: .periodType) ?? .normal
        purchasedAt = try c.decodeIfPresent(Date.self, forKey: .purchasedAt)
        originalPurchasedAt = try c.decodeIfPresent(Date.self, forKey: .originalPurchasedAt)
        expiresAt = try c.decodeIfPresent(Date.self, forKey: .expiresAt)
        willRenew = try c.decodeIfPresent(Bool.self, forKey: .willRenew) ?? false
        isSandbox = try c.decodeIfPresent(Bool.self, forKey: .isSandbox) ?? false
        priceMicros = try c.decodeIfPresent(Int64.self, forKey: .priceMicros)
        currency = try c.decodeIfPresent(String.self, forKey: .currency)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(productID, forKey: .productID)
        // Ham değer yazılır; önbellekten okunduğunda `test` gibi değerler kaybolmaz.
        try c.encode(storeIdentifier, forKey: .store)
        try c.encode(status, forKey: .status)
        try c.encode(periodType, forKey: .periodType)
        try c.encodeIfPresent(purchasedAt, forKey: .purchasedAt)
        try c.encodeIfPresent(originalPurchasedAt, forKey: .originalPurchasedAt)
        try c.encodeIfPresent(expiresAt, forKey: .expiresAt)
        try c.encode(willRenew, forKey: .willRenew)
        try c.encode(isSandbox, forKey: .isSandbox)
        try c.encodeIfPresent(priceMicros, forKey: .priceMicros)
        try c.encodeIfPresent(currency, forKey: .currency)
    }

    /// İşlem Monaryo Test Store'unda mı yapıldı (sözleşme 3.9)?
    public var isTestStore: Bool {
        storeIdentifier == "test"
    }
}

/// Abonelik dışı (tek seferlik) satın alma.
public struct NonSubscriptionTransaction: Sendable, Codable, Hashable {
    public let productID: String
    public let store: Store
    public let purchasedAt: Date?
    public let transactionID: String
    public let isSandbox: Bool

    enum CodingKeys: String, CodingKey {
        case productID = "productId"
        case store, purchasedAt
        case transactionID = "transactionId"
        case isSandbox
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        productID = try c.decode(String.self, forKey: .productID)
        store = try c.decodeIfPresent(Store.self, forKey: .store) ?? .unknown
        purchasedAt = try c.decodeIfPresent(Date.self, forKey: .purchasedAt)
        transactionID = try c.decode(String.self, forKey: .transactionID)
        isSandbox = try c.decodeIfPresent(Bool.self, forKey: .isSandbox) ?? false
    }
}

/// Abonenin güncel hakları ve satın almaları (`GET /sdk/v1/subscribers/{appUserId}` yanıtı).
public struct CustomerInfo: Sendable, Codable, Hashable {
    public let appUserID: String
    public let originalAppUserID: String
    public let firstSeenAt: Date?
    /// Sunucunun bu bilgiyi hesapladığı an.
    public let requestedAt: Date
    /// Kullanıcının aboneliklerini yönetebileceği adres.
    public let managementURL: URL?
    /// Uygulamada tanımlı ve en az bir kez satın alınmış tüm haklar (etkin ya da değil).
    public internal(set) var entitlements: [String: EntitlementInfo]
    public let subscriptions: [SubscriptionInfo]
    public let nonSubscriptions: [NonSubscriptionTransaction]
    /// Bu bilginin geldiği yanıtın imza doğrulama sonucu (sözleşme 3.7). Önbellekten dönen değer, kaydedildiği
    /// andaki sonucu taşır; 1.1.0 öncesi önbellek kayıtlarında `notRequested` olur.
    public internal(set) var verification: VerificationResult

    enum CodingKeys: String, CodingKey {
        case appUserID = "appUserId"
        case originalAppUserID = "originalAppUserId"
        case firstSeenAt, requestedAt
        case managementURL = "managementUrl"
        case entitlements, subscriptions, nonSubscriptions
        case verification
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        appUserID = try c.decode(String.self, forKey: .appUserID)
        originalAppUserID = try c.decodeIfPresent(String.self, forKey: .originalAppUserID) ?? appUserID
        firstSeenAt = try c.decodeIfPresent(Date.self, forKey: .firstSeenAt)
        requestedAt = try c.decode(Date.self, forKey: .requestedAt)
        if let raw = try c.decodeIfPresent(String.self, forKey: .managementURL), !raw.isEmpty {
            managementURL = URL(string: raw)
        } else {
            managementURL = nil
        }
        entitlements = try c.decodeIfPresent([String: EntitlementInfo].self, forKey: .entitlements) ?? [:]
        subscriptions = try c.decodeIfPresent([SubscriptionInfo].self, forKey: .subscriptions) ?? []
        nonSubscriptions = try c.decodeIfPresent([NonSubscriptionTransaction].self, forKey: .nonSubscriptions) ?? []
        // Sunucu yanıtında bu alan yoktur; ağdan gelen değerde SDK sonucu ayrıca yazar.
        verification = (try? c.decodeIfPresent(VerificationResult.self, forKey: .verification)) ?? .notRequested
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(appUserID, forKey: .appUserID)
        try c.encode(originalAppUserID, forKey: .originalAppUserID)
        try c.encodeIfPresent(firstSeenAt, forKey: .firstSeenAt)
        try c.encode(requestedAt, forKey: .requestedAt)
        try c.encodeIfPresent(managementURL?.absoluteString, forKey: .managementURL)
        try c.encode(entitlements, forKey: .entitlements)
        try c.encode(subscriptions, forKey: .subscriptions)
        try c.encode(nonSubscriptions, forKey: .nonSubscriptions)
        try c.encode(verification, forKey: .verification)
    }

    /// Sunucuya hiç ulaşılamamış kullanıcının boş bilgisi; yalnız geçici hak gösterilecekse kullanılır.
    init(unsyncedAppUserID: String, at date: Date) {
        appUserID = unsyncedAppUserID
        originalAppUserID = unsyncedAppUserID
        firstSeenAt = nil
        requestedAt = date
        managementURL = nil
        entitlements = [:]
        subscriptions = []
        nonSubscriptions = []
        verification = .notRequested
    }

    /// Etkin haklardan en az biri geçici mi: cihazda doğrulandı, sunucu henüz onaylamadı (sözleşme 7.7)?
    public var hasProvisionalEntitlements: Bool {
        entitlements.values.contains { $0.isActive && $0.isProvisional }
    }

    /// Yalnız etkin haklar.
    public var activeEntitlements: [String: EntitlementInfo] {
        entitlements.filter { $0.value.isActive }
    }

    /// Verilen hak etkin mi?
    public func isEntitlementActive(_ identifier: String) -> Bool {
        entitlements[identifier]?.isActive ?? false
    }

    /// Bitiş zamanı `date` anından önce olan hakları etkin olmayan olarak döndürür.
    func deactivatingExpiredEntitlements(at date: Date) -> CustomerInfo {
        var copy = self
        for (key, entitlement) in entitlements where entitlement.isActive {
            guard let expiresAt = entitlement.expiresAt, expiresAt <= date else { continue }
            copy.entitlements[key]?.isActive = false
        }
        return copy
    }

    /// `requestedAt` dışındaki içerik aynı mı? Dinleyicilere gereksiz bildirim gitmesini önler.
    func hasSameContent(as other: CustomerInfo) -> Bool {
        appUserID == other.appUserID
            && originalAppUserID == other.originalAppUserID
            && firstSeenAt == other.firstSeenAt
            && managementURL == other.managementURL
            && entitlements == other.entitlements
            && subscriptions == other.subscriptions
            && nonSubscriptions == other.nonSubscriptions
            && verification == other.verification
    }
}
