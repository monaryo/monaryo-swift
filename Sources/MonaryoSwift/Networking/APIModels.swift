import Foundation

/// `{ "subscriber": … }` yanıtı (3.1 ve 3.2).
struct SubscriberResponse: Decodable, Sendable {
    var subscriber: CustomerInfo
    /// İşlem başka bir kullanıcıya aitse sunucu `false` döndürür.
    let transferred: Bool?
}

/// `POST /sdk/v1/subscribers/{appUserId}/identify` yanıtı.
struct IdentifyResponse: Decodable, Sendable {
    var subscriber: CustomerInfo
    let created: Bool
}

/// `POST /sdk/v1/subscribers/{appUserId}/identify` gövdesi.
struct IdentifyRequest: Encodable, Sendable {
    let newAppUserId: String
}

/// `POST /sdk/v1/web-redemptions` gövdesi (sözleşme 3.16).
struct WebRedemptionRequest: Encodable, Sendable {
    let appUserId: String
    let code: String
}

/// Apple (StoreKit 2) için `POST /sdk/v1/purchases` gövdesi.
struct ApplePurchaseRequest: Encodable, Sendable {
    let appUserId: String
    let store: String = "apple"
    let signedTransaction: String
    let presentedOfferingId: String?
    let priceMicros: Int64?
    let currency: String?

    enum CodingKeys: String, CodingKey {
        case appUserId, store, signedTransaction, presentedOfferingId, priceMicros, currency
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(appUserId, forKey: .appUserId)
        try c.encode(store, forKey: .store)
        try c.encode(signedTransaction, forKey: .signedTransaction)
        try c.encodeIfPresent(presentedOfferingId, forKey: .presentedOfferingId)
        // Fiyat ve para birimi yalnız birlikte gönderilir.
        if let priceMicros, let currency {
            try c.encode(priceMicros, forKey: .priceMicros)
            try c.encode(currency, forKey: .currency)
        }
    }
}

/// `GET /sdk/v1/offers` yanıtı (sözleşme 3.8.1).
struct OffersResponse: Decodable, Sendable {
    let offers: [StoreOffer]
}

/// `POST /sdk/v1/offers/sign` gövdesi (sözleşme 3.8.2).
struct SignOfferRequest: Encodable, Sendable {
    let appUserId: String
    let productId: String
    let offerIdentifier: String
    /// Küçük harf UUID; satın almada `.appAccountToken` olarak aynı değer kullanılır.
    let appAccountToken: String?
}

/// `POST /sdk/v1/offers/sign` yanıtı: Apple promosyon teklifi imzası (sözleşme 3.8.2).
struct PromotionalOfferSignature: Decodable, Sendable, Equatable {
    let keyIdentifier: String
    let productId: String
    let offerIdentifier: String
    let nonce: String
    /// Unix milisaniye.
    let timestamp: Int64
    /// ECDSA P-256 SHA-256, DER, standart base64 (eski yöntem).
    let signature: String
    /// ES256 compact JWS (StoreKit `promotionalOffer(_:compactJWS:)`).
    let jws: String?
    let expiresAt: String?
}

/// `POST /sdk/v1/test-store/purchases` gövdesi (sözleşme 3.9.1). `nil` alanlar gönderilmez.
struct TestStorePurchaseRequest: Encodable, Sendable {
    let appUserId: String
    let productId: String
    let period: String?
    let presentedOfferingId: String?
}

/// `POST /sdk/v1/test-store/purchases` yanıtı.
struct TestStorePurchaseResponse: Decodable, Sendable {
    struct Transaction: Decodable, Sendable {
        let productId: String
        let transactionId: String
    }

    var subscriber: CustomerInfo
    let transaction: Transaction?
}

/// `POST /sdk/v1/subscribers/{appUserId}/attributes` gövdesi. `nil` değer JSON `null` olarak yazılır (silme).
struct AttributesRequest: Encodable, Sendable {
    let attributes: [String: String?]

    private struct DynamicKey: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    enum CodingKeys: String, CodingKey {
        case attributes
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        var nested = c.nestedContainer(keyedBy: DynamicKey.self, forKey: .attributes)
        for (key, value) in attributes {
            if let value {
                try nested.encode(value, forKey: DynamicKey(stringValue: key))
            } else {
                try nested.encodeNil(forKey: DynamicKey(stringValue: key))
            }
        }
    }
}

/// `GET /sdk/v1/offerings` yanıtı. Çevrimdışı kullanım için önbelleğe yazılabilmesi amacıyla `Codable`'dır.
struct OfferingsResponse: Codable, Sendable {
    struct OfferingDTO: Codable, Sendable {
        let identifier: String
        let description: String?
        let metadata: [String: JSONValue]?
        let packages: [PackageDTO]
        /// Yayınlanmış paywall (sözleşme 3.4.1); yoksa alan hiç gelmez.
        let paywall: PaywallDTO?
    }

    struct PackageDTO: Codable, Sendable {
        let identifier: String
        let platformProductIds: [String: String]
        /// Mağazaya göre ürün ayrıntıları (sözleşme 3.11.1); eski sunucularda gelmez.
        let products: ProductsDTO?
    }

    /// Yalnız `web` alanı okunur. Alan bozuk ya da tanınmayan biçimdeyse yok sayılır; teklifler etkilenmez.
    struct ProductsDTO: Codable, Sendable {
        let web: WebProduct?

        init(from decoder: Decoder) throws {
            let container = try? decoder.container(keyedBy: CodingKeys.self)
            let product = container.flatMap { try? $0.decode(WebProduct.self, forKey: .web) }
            web = product.flatMap { $0.productId.isEmpty || $0.currency.isEmpty || $0.priceMicros < 0 ? nil : $0 }
        }

        private enum CodingKeys: String, CodingKey { case web }
    }

    /// Paywall belgesi ham JSON olarak tutulur; şema sürümü desteklenmese bile teklifler çözülebilir.
    struct PaywallDTO: Codable, Sendable {
        let id: String
        let version: Int
        let experimentId: String?
        let variant: String?
        /// Paywall'un geldiği yerleşim; yalnız yerleşimle istenince ve sunucu destekliyorsa bulunur.
        let placement: String?
        let document: JSONValue
        /// Çıkış teklifi; ham tutulur, bozuksa yok sayılır (bkz. `PaywallOfferingLinker`).
        let exitOffer: JSONValue?
    }

    struct ExperimentDTO: Codable, Sendable {
        let id: String
        let variant: String
    }

    let currentOfferingId: String?
    let offerings: [OfferingDTO]
    /// Abone bir deneye atanmışsa bulunur.
    let experiment: ExperimentDTO?
    /// Sunucuya ulaşılamazken kullanılacak ürün → hak eşlemesi (sözleşme 3.4.4); eski sunucularda gelmez.
    var productEntitlements: ProductEntitlementMap?
}

/// `POST /sdk/v1/subscribers/{appUserId}/apple-ads-attribution` gövdesi (sözleşme 3.15).
struct AppleAdsAttributionRequest: Encodable, Sendable {
    let token: String
}

/// `POST /sdk/v1/subscribers/{appUserId}/apple-ads-attribution` yanıtı.
struct AppleAdsAttributionResponse: Decodable, Sendable {
    let status: AppleAdsAttributionStatus
}

/// `GET /sdk/v1/flows/{flowId}` yanıtı (sözleşme 3.13.1).
struct FlowResponse: Decodable, Sendable {
    let flow: MonaryoFlow
}

/// `POST /sdk/v1/events` içindeki tek paywall (3.6), satın alma denemesi (3.6.1) ya da akış (3.13.2) olayı. `nil` alanlar
/// gönderilmez.
struct PaywallEventPayload: Codable, Sendable, Equatable {
    let id: String
    let type: String
    let appUserId: String
    let occurredAt: String
    /// Paywall olaylarında zorunludur; akış olaylarında gönderilmez.
    var offeringId: String?
    var paywallId: String?
    var paywallVersion: Int?
    var experimentId: String?
    var variant: String?
    var packageId: String?
    let locale: String?
    var placement: String?
    /// Yalnız `true` iken gönderilir: alanı tanımayan eski sunucu öteki olayları reddetmez.
    var exitOffer: Bool?
    var flowId: String?
    var flowVersion: Int?
    var sessionId: String?
    var sequence: Int?
    var screenId: String?
    var questionId: String?
    var optionIds: [String]?
    /// Satın alma denemesi olaylarında zorunlu: `apple` ya da `test`.
    var store: String?
    /// `purchase_*` türlerinde mağaza ürün kimliği.
    var productId: String?
    /// `purchase_failed` ve `restore_failed` için hata nedeni.
    var errorCode: String?
    /// Mağazanın ham hata kodu; kişisel veri içermez.
    var storeCode: String?
    /// Müşteri merkezi olaylarında anketteki neden, isteğe bağlı açıklama ve gösterilen teklif (sözleşme 3.14.3).
    var reasonId: String?
    var comment: String?
    var offerId: String?
}

/// `POST /sdk/v1/customer-center/promotional-access` gövdesi (sözleşme 3.14.2).
struct CustomerCenterAccessRequest: Encodable, Sendable {
    let appUserId: String
    let sessionId: String
    let offerId: String
    let store: String
    let productId: String
}

/// Gövdesi kullanılmayan başarılı yanıt.
struct IgnoredResponse: Decodable, Sendable {
    init(from decoder: Decoder) throws {}
}

/// `POST /sdk/v1/events` gövdesi.
struct EventsRequest: Encodable, Sendable {
    let events: [PaywallEventPayload]
}

/// `POST /sdk/v1/events` yanıtı.
struct EventsResponse: Decodable, Sendable {
    let accepted: Int
    let duplicates: Int
}

/// Sözleşmedeki hata gövdesi.
struct ErrorBody: Decodable {
    let status: Int?
    let code: String?
    let title: String?
    let detail: String?
    let fields: [String: String]?
    let traceId: String?

    enum CodingKeys: String, CodingKey {
        case status, code, title, detail, fields
        case traceId = "trace_id"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        status = try? c.decodeIfPresent(Int.self, forKey: .status)
        code = try? c.decodeIfPresent(String.self, forKey: .code)
        title = try? c.decodeIfPresent(String.self, forKey: .title)
        detail = try? c.decodeIfPresent(String.self, forKey: .detail)
        traceId = try? c.decodeIfPresent(String.self, forKey: .traceId)
        // `fields` değerleri metin değilse JSON gösterimine çevrilir.
        if let raw = try? c.decodeIfPresent([String: JSONValue].self, forKey: .fields) {
            var result: [String: String] = [:]
            for (key, value) in raw {
                if let text = value.stringValue {
                    result[key] = text
                } else if let data = try? JSONEncoder().encode(value), let text = String(data: data, encoding: .utf8) {
                    result[key] = text
                }
            }
            fields = result
        } else {
            fields = nil
        }
    }
}
