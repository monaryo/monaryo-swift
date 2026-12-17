import Foundation

/// Bir sanal para birimindeki bakiye (sözleşme 3.10). Tutarlar tamsayıdır ve gerçek para değildir.
public struct WalletBalance: Sendable, Hashable, Codable {
    /// Para biriminin konsoldaki anahtarı (ör. `gems`).
    public let currency: String
    public let name: String
    public let balance: Int64
    /// Son hareketin zamanı; bu birimde henüz hareket yoksa `nil`.
    public let updatedAt: Date?

    public init(currency: String, name: String, balance: Int64, updatedAt: Date? = nil) {
        self.currency = currency
        self.name = name
        self.balance = balance
        self.updatedAt = updatedAt
    }
}

/// Abonenin cüzdanı (`GET /sdk/v1/subscribers/{appUserId}/wallet`).
public struct Wallet: Sendable, Hashable, Codable {
    public let appUserID: String
    public let balances: [WalletBalance]
    /// Yanıt imzası doğrulamasının sonucu (sözleşme 3.7).
    public internal(set) var verification: CustomerInfo.VerificationResult

    enum CodingKeys: String, CodingKey {
        case appUserID = "appUserId"
        case balances, verification
    }

    public init(
        appUserID: String,
        balances: [WalletBalance],
        verification: CustomerInfo.VerificationResult = .notRequested
    ) {
        self.appUserID = appUserID
        self.balances = balances
        self.verification = verification
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        appUserID = try c.decode(String.self, forKey: .appUserID)
        balances = try c.decode([WalletBalance].self, forKey: .balances)
        // Sunucu yanıtında bu alan yoktur; ağdan gelen değerde SDK sonucu ayrıca yazar.
        verification = try c.decodeIfPresent(CustomerInfo.VerificationResult.self, forKey: .verification) ?? .notRequested
    }
}

/// Cüzdan defterindeki tek hareket.
public struct WalletTransaction: Sendable, Hashable, Codable, Identifiable {
    /// Hareketin nedeni. Sunucu yeni nedenler ekleyebilir; tanınmayan değer `rawValue` ile korunur, bu yüzden
    /// `switch` içinde `default` kullanın.
    public struct Reason: RawRepresentable, Hashable, Sendable, Codable {
        public let rawValue: String

        public init(rawValue: String) {
            self.rawValue = rawValue
        }

        public init(from decoder: Decoder) throws {
            rawValue = try decoder.singleValueContainer().decode(String.self)
        }

        public func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            try container.encode(rawValue)
        }

        public static let purchase = Reason(rawValue: "purchase")
        public static let grant = Reason(rawValue: "grant")
        public static let spend = Reason(rawValue: "spend")
        public static let refund = Reason(rawValue: "refund")
        public static let adjustment = Reason(rawValue: "adjustment")
        public static let expire = Reason(rawValue: "expire")
    }

    public let id: String
    public let currency: String
    /// İşaretli tutar; harcamada eksi.
    public let amount: Int64
    public let reason: Reason
    /// Bu hareketten sonraki bakiye.
    public let balanceAfter: Int64
    /// Geliştiricinin verdiği referans.
    public let reference: String?
    /// Mağaza satın almasından doğan harekette ham mağaza değeri (`apple`, `google`, `test` …).
    public let storeIdentifier: String?
    public let storeTransactionID: String?
    public let createdAt: Date

    /// `storeIdentifier` değerinin tip güvenli karşılığı; tanınmayan mağazada `.unknown`.
    public var store: Store? {
        storeIdentifier.map { Store(rawValue: $0) ?? .unknown }
    }

    enum CodingKeys: String, CodingKey {
        case id, currency, amount, reason, balanceAfter, reference
        case storeIdentifier = "store"
        case storeTransactionID = "storeTransactionId"
        case createdAt
    }

    public init(
        id: String,
        currency: String,
        amount: Int64,
        reason: Reason,
        balanceAfter: Int64,
        reference: String? = nil,
        storeIdentifier: String? = nil,
        storeTransactionID: String? = nil,
        createdAt: Date
    ) {
        self.id = id
        self.currency = currency
        self.amount = amount
        self.reason = reason
        self.balanceAfter = balanceAfter
        self.reference = reference
        self.storeIdentifier = storeIdentifier
        self.storeTransactionID = storeTransactionID
        self.createdAt = createdAt
    }
}

/// Defterin yeniden eskiye sıralı bir sayfası.
public struct WalletTransactionPage: Sendable, Hashable, Codable {
    public let transactions: [WalletTransaction]
    /// Sonraki sayfanın imleci; son sayfada `nil`.
    public let nextCursor: String?
    public internal(set) var verification: CustomerInfo.VerificationResult

    enum CodingKeys: String, CodingKey {
        case transactions, nextCursor, verification
    }

    public init(
        transactions: [WalletTransaction],
        nextCursor: String? = nil,
        verification: CustomerInfo.VerificationResult = .notRequested
    ) {
        self.transactions = transactions
        self.nextCursor = nextCursor
        self.verification = verification
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        transactions = try c.decode([WalletTransaction].self, forKey: .transactions)
        nextCursor = try c.decodeIfPresent(String.self, forKey: .nextCursor)
        // Sunucu yanıtında bu alan yoktur; ağdan gelen değerde SDK sonucu ayrıca yazar.
        verification = try c.decodeIfPresent(CustomerInfo.VerificationResult.self, forKey: .verification) ?? .notRequested
    }
}

/// Bakiyeyi değiştiren bir işlemin sonucu.
public struct WalletOperation: Sendable, Hashable, Codable {
    public let appUserID: String
    public let transaction: WalletTransaction
    /// İşlemden hemen sonraki bakiye (`transaction.currency` biriminde). Aynı `idempotencyKey` ile yinelenen istekte
    /// ilk işlemin bakiyesidir; güncel değer için `Monaryo.wallet()` kullanılır.
    public let balance: Int64
    public internal(set) var verification: CustomerInfo.VerificationResult

    enum CodingKeys: String, CodingKey {
        case appUserID = "appUserId"
        case transaction, balance, verification
    }

    /// Sözleşmedeki `{ "currency", "balance" }` sarmalı.
    private struct Balance: Codable {
        let currency: String
        let balance: Int64
    }

    public init(
        appUserID: String,
        transaction: WalletTransaction,
        balance: Int64,
        verification: CustomerInfo.VerificationResult = .notRequested
    ) {
        self.appUserID = appUserID
        self.transaction = transaction
        self.balance = balance
        self.verification = verification
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        appUserID = try c.decode(String.self, forKey: .appUserID)
        transaction = try c.decode(WalletTransaction.self, forKey: .transaction)
        balance = try c.decode(Balance.self, forKey: .balance).balance
        // Sunucu yanıtında bu alan yoktur; ağdan gelen değerde SDK sonucu ayrıca yazar.
        verification = try c.decodeIfPresent(CustomerInfo.VerificationResult.self, forKey: .verification) ?? .notRequested
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(appUserID, forKey: .appUserID)
        try c.encode(transaction, forKey: .transaction)
        try c.encode(Balance(currency: transaction.currency, balance: balance), forKey: .balance)
        try c.encode(verification, forKey: .verification)
    }
}

/// `POST …/wallet/spend` gövdesi.
struct SpendCurrencyRequest: Encodable, Sendable {
    let currency: String
    let amount: Int64
    let reference: String?
}
