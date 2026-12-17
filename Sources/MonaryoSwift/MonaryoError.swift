import Foundation

/// Monaryo SDK'sının ürettiği tüm hatalar.
///
/// Her hata `code`, `status` ve `traceId` alanlarını taşır. Sunucudan gelen hatalarda bu değerler
/// sözleşmedeki hata gövdesinden (`code`, `status`, `trace_id`) okunur; yerel hatalarda `status` ve
/// `traceId` boştur.
///
/// - Important: Minor sürümlerde yeni hatalar eklenebilir. 1.1.0'dan itibaren yeni yerel hatalar yeni bir
///   `case` olarak değil, `client(ClientError)` üzerinden ve genişletilebilir `ClientError.Code` değerleriyle
///   taşınır; sunucu kodları da genişletilebilir `MonaryoError.Code` ile temsil edilir. Bu türler üzerinde
///   `switch` yazarken her zaman bir `default` dalı kullanın ve mümkünse karşılaştırmayı `code` /
///   `knownCode` ile yapın.
public enum MonaryoError: Error, Sendable, Equatable {
    /// SDK yanlış yapılandırıldı (ör. `msk_` gizli anahtar, boş anahtar, geçersiz temel adres).
    case invalidConfiguration(reason: String)
    /// `appUserID` sözleşmedeki biçime uymuyor (1–128 karakter, `[A-Za-z0-9._:@-]`).
    case invalidAppUserID(String)
    /// Ağ hatası: bağlantı yok, zaman aşımı vb.
    case network(URLError)
    /// Monaryo API'si hata gövdesiyle yanıt verdi.
    case server(ServerError)
    /// Başarılı bir yanıt beklenen biçimde çözülemedi.
    case decoding(description: String)
    /// Kullanıcı satın alma akışını iptal etti.
    case purchaseCancelled
    /// Satın alma onay bekliyor (ör. Ask to Buy / Satın Almak İçin Sor).
    case paymentPending
    /// Ürün mağazada bulunamadı.
    case productNotAvailable(productID: String)
    /// StoreKit kaynaklı bir hata oluştu. Nedeni `failureReason`, mağazanın ham kodu `storeCode` alanındadır.
    case store(description: String)
    /// Öznitelikler istemci tarafı doğrulamadan geçemedi; `fields` hatalı anahtarları içerir.
    /// Kodu sunucudaki karşılığıyla aynıdır: `validation_failed`.
    case invalidAttributes(fields: [String: String])
    /// Paywall belgesinin şema sürümü bu SDK'nın desteklediğinden büyük; paywall çizilmez.
    case unsupportedPaywallSchema(version: Int)
    /// Paywall belgesi biçim ya da yapı kurallarına uymuyor.
    case invalidPaywall(reason: String)
    /// Paywall çizilemiyor (teklifte paywall yok ya da mağazada hiç paket bulunamadı).
    case paywallUnavailable(reason: String)
    /// SDK'nın ürettiği diğer yerel hatalar (1.1.0+): imza doğrulaması, teklifler, sunum vb.
    /// Ayrıntı ve genişletilebilir kod `ClientError` içindedir.
    case client(ClientError)

    /// SDK içinde oluşan yerel hata. Yeni yerel hatalar bu türe yeni `Code` değerleri olarak eklenir;
    /// `MonaryoError`'a yeni `case` eklenmez.
    public struct ClientError: Error, Sendable, Equatable {
        /// Genişletilebilir yerel hata kodu. Minor sürümlerde yeni değerler eklenebilir; `switch` içinde
        /// `default` kullanın.
        public struct Code: RawRepresentable, Hashable, Sendable {
            public let rawValue: String

            public init(rawValue: String) {
                self.rawValue = rawValue
            }

            /// Yanıt imzası doğrulanamadı (`entitlementVerification = .enforced`, sözleşme 3.7.3).
            public static let signatureVerificationFailed = Code(rawValue: "signature_verification_failed")
            /// Teklif bu platformda ya da bu yolla kullanılamıyor (ör. iOS'ta Google teklifi, iOS 18 öncesinde
            /// win-back, `purchase` ile teklif kodu, Test Store'da teklif).
            public static let offerNotSupported = Code(rawValue: "offer_not_supported")
            /// Kullanıcı teklif için uygun değil (ör. win-back teklifi StoreKit ürününde yok). Sunucunun aynı
            /// adlı koduyla eşleşir.
            public static let offerNotEligible = Code(rawValue: "offer_not_eligible")
            /// Sistem ekranı gösterilemedi (etkin pencere sahnesi yok ya da işletim sistemi desteklemiyor).
            public static let presentationUnavailable = Code(rawValue: "presentation_unavailable")
            /// İstek gönderilmeden reddedildi; ayrıntı `fields` içindedir. Sunucunun aynı adlı koduyla eşleşir.
            public static let validationFailed = Code(rawValue: "validation_failed")
            /// Gözlemci kipinde (`observerMode: true`) satın almayı uygulamanın kendi kodu yapar; SDK'nın satın alma
            /// işlevleri ve hazır paywall'u kapalıdır.
            public static let observerModeEnabled = Code(rawValue: "observer_mode_enabled")
            /// `recordPurchase` yalnız gözlemci kipinde çağrılır; olağan kipte SDK işlemleri kendisi bildirir.
            public static let observerModeRequired = Code(rawValue: "observer_mode_required")
            /// Bildirilmek istenen işlem cihazdaki StoreKit geçmişinde bulunamadı.
            public static let transactionNotFound = Code(rawValue: "transaction_not_found")
            /// AdServices ilişkilendirme jetonu bu cihazda ya da şu anda alınamadı.
            public static let appleAdsUnavailable = Code(rawValue: "apple_ads_unavailable")
            /// Başarılı harcama yanıtı çözülemedi; kodu `MonaryoError.decoding` ile aynıdır, ek olarak
            /// `idempotencyKey` taşır.
            public static let decodingFailed = Code(rawValue: "decoding_failed")
        }

        public let code: Code
        /// Geliştiriciye yönelik açıklama.
        public let message: String
        /// `validation_failed` hatasında alan bazlı nedenler.
        public let fields: [String: String]
        /// Başarısız harcamanın `Idempotency-Key` değeri (bkz. `MonaryoError.idempotencyKey`).
        public internal(set) var idempotencyKey: String?

        public init(code: Code, message: String, fields: [String: String] = [:], idempotencyKey: String? = nil) {
            self.code = code
            self.message = message
            self.fields = fields
            self.idempotencyKey = idempotencyKey
        }
    }

    /// Sunucunun döndürdüğü hata gövdesi.
    public struct ServerError: Sendable, Equatable {
        public let status: Int
        public let code: String
        public let title: String?
        public let detail: String?
        public let fields: [String: String]
        public let traceId: String?
        /// Başarısız harcamanın `Idempotency-Key` değeri (bkz. `MonaryoError.idempotencyKey`).
        public internal(set) var idempotencyKey: String?

        public init(
            status: Int,
            code: String,
            title: String? = nil,
            detail: String? = nil,
            fields: [String: String] = [:],
            traceId: String? = nil,
            idempotencyKey: String? = nil
        ) {
            self.status = status
            self.code = code
            self.title = title
            self.detail = detail
            self.fields = fields
            self.traceId = traceId
            self.idempotencyKey = idempotencyKey
        }
    }

    /// Sözleşmede tanımlı bilinen sunucu hata kodları.
    ///
    /// 1.1.0'dan itibaren genişletilebilir bir yapıdır (önceden `enum`): sunucu yeni kodlar ekleyebilir ve
    /// minor sürümlerde yeni sabitler eklenebilir. `switch` içinde `default` kullanın.
    public struct Code: RawRepresentable, Hashable, Sendable, CaseIterable {
        public let rawValue: String

        /// Boş metin dışındaki her kodu kabul eder; bu SDK sürümünün tanıyıp tanımadığını `allCases` gösterir.
        public init?(rawValue: String) {
            guard !rawValue.isEmpty else { return nil }
            self.rawValue = rawValue
        }

        private init(known rawValue: String) {
            self.rawValue = rawValue
        }

        public static let invalidApiKey = Code(known: "invalid_api_key")
        public static let secretKeyRequired = Code(known: "secret_key_required")
        public static let publicKeyNotAllowed = Code(known: "public_key_not_allowed")
        public static let validationFailed = Code(known: "validation_failed")
        public static let subscriberNotFound = Code(known: "subscriber_not_found")
        public static let storeVerificationFailed = Code(known: "store_verification_failed")
        public static let storeNotConfigured = Code(known: "store_not_configured")
        public static let storeUnavailable = Code(known: "store_unavailable")
        public static let productNotConfigured = Code(known: "product_not_configured")
        public static let environmentMismatch = Code(known: "environment_mismatch")
        public static let rateLimited = Code(known: "rate_limited")
        /// `X-Monaryo-Nonce` biçimi geçersiz (sözleşme 3.7).
        public static let invalidNonce = Code(known: "invalid_nonce")
        /// Teklif uygulamada kayıtlı değil (sözleşme 3.8).
        public static let offerNotFound = Code(known: "offer_not_found")
        /// Abone teklif için uygun değil ya da teklif pasif/süresi dışında (sözleşme 3.8).
        public static let offerNotEligible = Code(known: "offer_not_eligible")
        /// Uygulamada Test Store kapalı (sözleşme 3.9).
        public static let testStoreDisabled = Code(known: "test_store_disabled")
        /// Cüzdan bakiyesi yetersiz (sözleşme 3.10).
        public static let insufficientBalance = Code(known: "insufficient_balance")
        /// Aynı `Idempotency-Key` farklı bir gövdeyle kullanıldı.
        public static let idempotencyKeyReused = Code(known: "idempotency_key_reused")
        /// Uygulamada istemciden harcama kapalı; harcama sunucudan yapılmalıdır.
        public static let clientSpendDisabled = Code(known: "client_spend_disabled")
        /// Sanal para birimi tanımlı değil ya da arşivlenmiş.
        public static let currencyNotFound = Code(known: "currency_not_found")
        /// İşlem bakiyeyi izin verilen üst sınırın üzerine çıkarırdı.
        public static let balanceLimitExceeded = Code(known: "balance_limit_exceeded")

        /// Karşılama akışı yok, arşivde ya da uygulamanın ortamında yayında değil (sözleşme 3.13).
        public static let flowNotFound = Code(known: "flow_not_found")

        /// Kullanma kodu yanlış ya da bilinmiyor (sözleşme 3.16).
        public static let redemptionCodeInvalid = Code(known: "redemption_code_invalid")
        /// Kullanma kodunun süresi doldu; alıcı ödeme sonuç sayfasını yenileyince yeni kod alır.
        public static let redemptionCodeExpired = Code(known: "redemption_code_expired")
        /// Web satın alması başka bir kullanıcıya bağlanmış.
        public static let redemptionCodeUsed = Code(known: "redemption_code_used")

        /// Bu SDK sürümünün bildiği kodlar.
        public static let allCases: [Code] = [
            .invalidApiKey, .secretKeyRequired, .publicKeyNotAllowed, .validationFailed, .subscriberNotFound,
            .storeVerificationFailed, .storeNotConfigured, .storeUnavailable, .productNotConfigured,
            .environmentMismatch, .rateLimited, .invalidNonce, .offerNotFound, .offerNotEligible, .testStoreDisabled,
            .insufficientBalance, .idempotencyKeyReused, .clientSpendDisabled, .currencyNotFound, .balanceLimitExceeded,
            .flowNotFound, .redemptionCodeInvalid, .redemptionCodeExpired, .redemptionCodeUsed,
        ]
    }

    /// Hata kodu. Sunucu hatalarında sunucunun `code` değeri, yerel hatalarda SDK'ya özgü bir koddur.
    public var code: String {
        switch self {
        case .invalidConfiguration: return "invalid_configuration"
        case .invalidAppUserID: return "invalid_app_user_id"
        case .network: return "network_error"
        case .server(let error): return error.code
        case .decoding: return "decoding_failed"
        case .purchaseCancelled: return "purchase_cancelled"
        case .paymentPending: return "payment_pending"
        case .productNotAvailable: return "product_not_available"
        case .store: return "store_error"
        case .invalidAttributes: return Code.validationFailed.rawValue
        case .unsupportedPaywallSchema: return "unsupported_paywall_schema"
        case .invalidPaywall: return "invalid_paywall"
        case .paywallUnavailable: return "paywall_unavailable"
        case .client(let error): return error.code.rawValue
        }
    }

    /// HTTP durum kodu; yalnız sunucu hatalarında doludur.
    public var status: Int? {
        if case .server(let error) = self { return error.status }
        return nil
    }

    /// Sunucunun döndürdüğü izleme kimliği (`trace_id`); destek taleplerinde kullanılır.
    public var traceId: String? {
        if case .server(let error) = self { return error.traceId }
        return nil
    }

    /// `validation_failed` hatalarında alan bazlı doğrulama mesajları.
    public var fields: [String: String] {
        switch self {
        case .server(let error): return error.fields
        case .invalidAttributes(let fields): return fields
        case .client(let error): return error.fields
        default: return [:]
        }
    }

    /// Satın alma hata nedenleri (sözleşme 7.5); bütün platform SDK'larında aynı değerlerdir. Minor sürümlerde yeni
    /// nedenler eklenebilir.
    public enum FailureReason {
        /// Kullanıcı mağaza ekranını satın almadan kapattı; hata gösterilmez.
        public static let cancelled = "cancelled"
        /// Ödeme onay bekliyor (Ask to Buy, SCA); hak sonra açılır.
        public static let pending = "pending"
        /// Mağazaya ulaşılamadı; bağlantı denetlenip yeniden denenir.
        public static let networkError = "network_error"
        /// Mağaza geçici olarak yanıt vermiyor (yalnız Google Play).
        public static let storeUnavailable = "store_unavailable"
        /// Cihazda ödeme kapalı ya da kısıtlı (`PurchaseError.purchaseNotAllowed`).
        public static let billingUnavailable = "billing_unavailable"
        /// Ödeme yöntemindeki bakiye yetersiz (yalnız Google Play); başka bir ödeme yöntemi önerilir.
        public static let insufficientFunds = "insufficient_funds"
        /// İşlem bu işletim sistemi sürümünde desteklenmiyor (`StoreKitError.unsupported`).
        public static let featureNotSupported = "feature_not_supported"
        /// Ürün mağazada ya da bölgede satışta değil.
        public static let productNotAvailable = "product_not_available"
        /// Ürün zaten kullanıcıda (yalnız Google Play).
        public static let productAlreadyOwned = "product_already_owned"
        /// Ürün kullanıcıda değil (yalnız Google Play).
        public static let productNotOwned = "product_not_owned"
        /// Kullanıcı teklif için uygun değil; teklifsiz satın alma önerilir.
        public static let offerNotEligible = "offer_not_eligible"
        /// Teklif kimliği, fiyatı, imzası ya da parametreleri geçersiz (geliştirici hatası).
        public static let offerInvalid = "offer_invalid"
        /// Uygulamanın gereken yetkisi yok (`StoreKitError.notEntitled`).
        public static let notEntitled = "not_entitled"
        /// Satın alma isteği geçersiz (geliştirici hatası).
        public static let developerError = "developer_error"
        /// Mağaza beklenmeyen bir hata verdi; `storeCode` destek için saklanır.
        public static let storeProblem = "store_problem"
    }

    /// Mağaza kaynaklı hatanın sözleşme 7.5'teki nedeni (bkz. `FailureReason`); mağaza dışı hatalarda `nil`.
    ///
    /// `code` değişmez: StoreKit hataları `store_error` kodunu korur, ayrım bu alandadır. Aynı değer satın alma denemesi
    /// olaylarında (sözleşme 3.6.1) `errorCode` olarak gönderilir.
    ///
    /// - Note: Alan `LocalizedError.failureReason` gereksinimini de karşılar; `NSError.localizedFailureReason` bu değeri verir.
    public var failureReason: String? {
        switch self {
        case .purchaseCancelled:
            return FailureReason.cancelled
        case .paymentPending:
            return FailureReason.pending
        case .productNotAvailable:
            return FailureReason.productNotAvailable
        case .store(let description):
            return StoreFailure.reason(forStoreCode: StoreFailure.storeCode(inDescription: description))
        case .client(let error) where error.code == .offerNotEligible:
            return FailureReason.offerNotEligible
        default:
            return nil
        }
    }

    /// Mağazanın ham hata kodu (ör. `StoreKitError.networkError`, `PurchaseError.productUnavailable`); bilinmiyorsa `nil`.
    /// En çok 80 yazdırılabilir ASCII karakterdir; hata iletisi ve kişisel veri içermez.
    public var storeCode: String? {
        if case .store(let description) = self {
            return StoreFailure.storeCode(inDescription: description)
        }
        return nil
    }

    private static let idempotencyKeyUserInfoKey = "MonaryoIdempotencyKey"

    /// Başarısız `spendCurrency` çağrısının `Idempotency-Key` değeri; diğer hatalarda `nil`.
    ///
    /// Sonuç belirsizse (`network_error`, 5xx, `decoding_failed`) harcamayı aynı girdi ve bu anahtarla, kimlik
    /// değişmeden yineleyin; sunucu en çok bir kez uygular.
    public var idempotencyKey: String? {
        switch self {
        case .network(let error): return error.userInfo[Self.idempotencyKeyUserInfoKey] as? String
        case .server(let error): return error.idempotencyKey
        case .client(let error): return error.idempotencyKey
        default: return nil
        }
    }

    /// Hatayı harcama anahtarıyla zenginleştirir. `case` listesi değişmediğinden anahtar ilişkili değerlerde taşınır.
    func withIdempotencyKey(_ key: String) -> MonaryoError {
        switch self {
        case .network(let error):
            var userInfo = error.userInfo
            userInfo[Self.idempotencyKeyUserInfoKey] = key
            return .network(URLError(error.code, userInfo: userInfo))
        case .server(var error):
            error.idempotencyKey = key
            return .server(error)
        case .client(var error):
            error.idempotencyKey = key
            return .client(error)
        case .decoding:
            return .client(.init(code: .decodingFailed, message: errorDescription ?? "", idempotencyKey: key))
        default:
            return self
        }
    }

    /// Kod bu SDK sürümünün bildiği sözleşme kodlarından biriyse tip güvenli karşılığı.
    public var knownCode: Code? {
        Code.allCases.first { $0.rawValue == code }
    }

    /// Önbellekteki değere geri dönülebilecek geçici (çevrimdışı/sunucu kaynaklı) hata mı?
    var allowsOfflineFallback: Bool {
        switch self {
        case .network:
            return true
        case .server(let error):
            return error.status >= 500 || error.status == 429
        default:
            return false
        }
    }
}

extension MonaryoError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .invalidConfiguration(let reason):
            return "Monaryo yapılandırması geçersiz: \(reason)"
        case .invalidAppUserID(let id):
            return "Geçersiz appUserID: \(id)"
        case .network(let error):
            return "Ağ hatası: \(error.localizedDescription)"
        case .server(let error):
            var text = "Monaryo API hatası \(error.status) (\(error.code))"
            if let detail = error.detail, !detail.isEmpty { text += ": \(detail)" }
            if let traceId = error.traceId { text += " [trace_id: \(traceId)]" }
            return text
        case .decoding(let description):
            return "Yanıt çözülemedi: \(description)"
        case .purchaseCancelled:
            return "Satın alma kullanıcı tarafından iptal edildi."
        case .paymentPending:
            return "Satın alma onay bekliyor."
        case .productNotAvailable(let productID):
            return "Ürün mağazada bulunamadı: \(productID)"
        case .store(let description):
            return "Mağaza hatası: \(description)"
        case .invalidAttributes(let fields):
            return "Geçersiz öznitelik: \(fields.keys.sorted().joined(separator: ", "))"
        case .unsupportedPaywallSchema(let version):
            return "Desteklenmeyen paywall şeması: \(version) (desteklenen en yüksek sürüm \(PaywallDocument.supportedSchemaVersion))."
        case .invalidPaywall(let reason):
            return "Paywall belgesi geçersiz: \(reason)"
        case .paywallUnavailable(let reason):
            return "Paywall gösterilemiyor: \(reason)"
        case .client(let error):
            return error.message
        }
    }
}

extension MonaryoError {
    /// Gözlemci kipinde SDK ile satın alma ya da hazır paywall denendiğinde fırlatılan hata (`observer_mode_enabled`).
    public static let observerModeActive = MonaryoError.client(.init(
        code: .observerModeEnabled,
        message: "SDK gözlemci kipinde (observerMode: true). Satın almayı kendi kodunuzla yapıp recordPurchase ile bildirin."
    ))
}
