import Foundation

/// Konsolda kayıtlı bir mağaza teklifi ve abonenin uygunluğu (`GET /sdk/v1/offers`, sözleşme 3.8.1).
public struct StoreOffer: Sendable, Hashable, Codable, Identifiable {
    /// Teklif türü. Sunucu yeni türler ekleyebilir; tanınmayan değer `rawValue` ile korunur, bu yüzden
    /// `switch` içinde `default` kullanın.
    public struct Kind: RawRepresentable, Hashable, Sendable, Codable {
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

        /// Apple promosyon teklifi; sunucu imzası gerekir (`purchase(package:offer:)`).
        public static let promotional = Kind(rawValue: "promotional")
        /// Apple win-back teklifi (iOS 18+ / macOS 15+); imza gerekmez.
        public static let winBack = Kind(rawValue: "win_back")
        /// Apple teklif kodu ya da Google promosyon kodu; satın alma değil, kod kullanımıdır
        /// (`presentOfferCodeRedeemSheet()` ya da `redemptionURL`).
        public static let offerCode = Kind(rawValue: "offer_code")
        /// Google Play temel plan teklifi; iOS SDK'sında satın alınamaz.
        public static let developerOffer = Kind(rawValue: "developer_offer")

        /// Bu SDK sürümünün tanıdığı tür mü?
        public var isKnown: Bool {
            [Kind.promotional, .winBack, .offerCode, .developerOffer].contains(self)
        }
    }

    /// Teklifin mağazası (`apple` ya da `google`).
    public let store: Store
    public let kind: Kind
    /// Mağaza ürün kimliği (Google'da temel plan eki olmadan).
    public let productID: String
    /// Mağazadaki teklif kimliği.
    public let offerIdentifier: String
    /// Konsolda girilen görünen ad.
    public let displayName: String
    /// Abone sunucu kurallarına göre uygun mu? Win-back için nihai kararı StoreKit verir.
    public let isEligible: Bool
    /// Satın almadan önce sunucu imzası gerekir mi (Apple promosyon teklifi)?
    public let requiresSignature: Bool
    /// Teklif kodu; yalnız uygun aboneye ve yalnız `offerCode` türünde gelir.
    public let code: String?
    /// Kod kullanım adresi; yalnız uygun aboneye ve yalnız `offerCode` türünde gelir.
    public let redemptionURL: URL?

    public var id: String { "\(store.rawValue)/\(productID)/\(kind.rawValue)/\(offerIdentifier)" }

    enum CodingKeys: String, CodingKey {
        case store, kind
        case productID = "productId"
        case offerIdentifier, displayName
        case isEligible = "eligible"
        case requiresSignature, code
        case redemptionURL = "redemptionUrl"
    }

    /// Köprüler ve testler için doğrudan oluşturma.
    public init(
        store: Store,
        kind: Kind,
        productID: String,
        offerIdentifier: String,
        displayName: String = "",
        isEligible: Bool = true,
        requiresSignature: Bool = false,
        code: String? = nil,
        redemptionURL: URL? = nil
    ) {
        self.store = store
        self.kind = kind
        self.productID = productID
        self.offerIdentifier = offerIdentifier
        self.displayName = displayName
        self.isEligible = isEligible
        self.requiresSignature = requiresSignature
        self.code = code
        self.redemptionURL = redemptionURL
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        store = try c.decodeIfPresent(Store.self, forKey: .store) ?? .unknown
        kind = try c.decode(Kind.self, forKey: .kind)
        productID = try c.decode(String.self, forKey: .productID)
        offerIdentifier = try c.decode(String.self, forKey: .offerIdentifier)
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? ""
        isEligible = try c.decodeIfPresent(Bool.self, forKey: .isEligible) ?? false
        requiresSignature = try c.decodeIfPresent(Bool.self, forKey: .requiresSignature) ?? false
        code = try c.decodeIfPresent(String.self, forKey: .code)
        if let raw = try c.decodeIfPresent(String.self, forKey: .redemptionURL), !raw.isEmpty {
            redemptionURL = URL(string: raw)
        } else {
            redemptionURL = nil
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(store, forKey: .store)
        try c.encode(kind, forKey: .kind)
        try c.encode(productID, forKey: .productID)
        try c.encode(offerIdentifier, forKey: .offerIdentifier)
        try c.encode(displayName, forKey: .displayName)
        try c.encode(isEligible, forKey: .isEligible)
        try c.encode(requiresSignature, forKey: .requiresSignature)
        try c.encodeIfPresent(code, forKey: .code)
        try c.encodeIfPresent(redemptionURL?.absoluteString, forKey: .redemptionURL)
    }
}
