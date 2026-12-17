import Foundation
import StoreKit

/// Mağaza hatasının sözleşme 7.5'teki nedeni ve mağazanın ham kodu.
///
/// `MonaryoError.store(description:)` 1.0'dan beri yalnız bir metin taşır ve `case` listesi geriye uyum için değişmez.
/// Bu yüzden ham kod açıklamanın başına `[StoreKitError.networkError]` biçiminde yazılır; `MonaryoError.storeCode` ve
/// `MonaryoError.failureReason` oradan okunur.
struct StoreFailure: Sendable, Equatable {
    /// Mağazanın ham kodu (ör. `StoreKitError.networkError`); StoreKit dışı bir hatada `nil` olabilir.
    let storeCode: String?
    /// Geliştiriciye yönelik, kişisel veri içermeyen açıklama.
    let detail: String

    /// Sözleşme 7.5'teki neden.
    var reason: String { Self.reason(forStoreCode: storeCode) }

    /// `MonaryoError.store` açıklaması.
    var description: String {
        guard let storeCode else { return detail }
        return "[\(storeCode)] \(detail)"
    }

    var error: MonaryoError { .store(description: description) }

    // MARK: - StoreKit hatalarından üretim

    /// StoreKit'in fırlattığı hatayı SDK hatasına çevirir. Kullanıcının vazgeçmesi ayrı bir sonuçtur; SDK'nın kendi
    /// hataları değişmeden geçer.
    static func monaryoError(for error: any Error) -> MonaryoError {
        if let error = error as? MonaryoError { return error }
        if case StoreKitError.userCancelled = error { return .purchaseCancelled }
        return StoreFailure(error).error
    }

    init(storeCode: String?, detail: String) {
        self.storeCode = storeCode.map(Self.sanitizeStoreCode)
        self.detail = detail
    }

    init(_ error: any Error) {
        let code: String
        var suffix = ""
        switch error {
        case let error as StoreKitError:
            code = "StoreKitError." + Self.caseName(of: error)
            if case .systemError(let underlying) = error {
                suffix = " (\(Self.domainAndCode(of: underlying)))"
            }
        case let error as Product.PurchaseError:
            code = "PurchaseError." + Self.caseName(of: error)
        default:
            code = Self.domainAndCode(of: error)
        }
        self.init(storeCode: code, detail: Self.detail(forReason: Self.reason(forStoreCode: code)) + suffix)
    }

    private static func caseName(of error: StoreKitError) -> String {
        if #available(iOS 15.4, macOS 12.3, *), case .notEntitled = error { return "notEntitled" }
        if #available(iOS 18.4, macOS 15.4, *), case .unsupported = error { return "unsupported" }
        switch error {
        case .unknown: return "unknown"
        case .userCancelled: return "userCancelled"
        case .networkError: return "networkError"
        case .systemError: return "systemError"
        case .notAvailableInStorefront: return "notAvailableInStorefront"
        default: return reflectedCaseName(of: error)
        }
    }

    private static func caseName(of error: Product.PurchaseError) -> String {
        switch error {
        case .invalidQuantity: return "invalidQuantity"
        case .productUnavailable: return "productUnavailable"
        case .purchaseNotAllowed: return "purchaseNotAllowed"
        case .ineligibleForOffer: return "ineligibleForOffer"
        case .invalidOfferIdentifier: return "invalidOfferIdentifier"
        case .invalidOfferPrice: return "invalidOfferPrice"
        case .invalidOfferSignature: return "invalidOfferSignature"
        case .missingOfferParameters: return "missingOfferParameters"
        default: return reflectedCaseName(of: error)
        }
    }

    /// StoreKit'in sonradan eklediği durumlar için yalnız `case` adı alınır; ilişkili değerler (ileti, adres) alınmaz.
    private static func reflectedCaseName(of error: any Error) -> String {
        let name = String(describing: error).prefix { $0.isASCII && ($0.isLetter || $0.isNumber) }
        return name.isEmpty ? "unknown" : String(name)
    }

    /// Hata alanı ve sayısal kodu (ör. `SKErrorDomain(2)`); hata iletisi alınmaz.
    private static func domainAndCode(of error: any Error) -> String {
        let bridged = error as NSError
        return "\(bridged.domain)(\(bridged.code))"
    }

    // MARK: - Neden eşlemesi (sözleşme 7.5)

    static func reason(forStoreCode storeCode: String?) -> String {
        switch storeCode {
        case "StoreKitError.userCancelled":
            return MonaryoError.FailureReason.cancelled
        case "StoreKitError.networkError":
            return MonaryoError.FailureReason.networkError
        case "PurchaseError.purchaseNotAllowed":
            return MonaryoError.FailureReason.billingUnavailable
        case "StoreKitError.unsupported":
            return MonaryoError.FailureReason.featureNotSupported
        case "PurchaseError.productUnavailable", "StoreKitError.notAvailableInStorefront":
            return MonaryoError.FailureReason.productNotAvailable
        case "PurchaseError.ineligibleForOffer":
            return MonaryoError.FailureReason.offerNotEligible
        case "PurchaseError.invalidOfferIdentifier", "PurchaseError.invalidOfferPrice",
             "PurchaseError.invalidOfferSignature", "PurchaseError.missingOfferParameters":
            return MonaryoError.FailureReason.offerInvalid
        case "StoreKitError.notEntitled":
            return MonaryoError.FailureReason.notEntitled
        case "PurchaseError.invalidQuantity":
            return MonaryoError.FailureReason.developerError
        default:
            return MonaryoError.FailureReason.storeProblem
        }
    }

    private static func detail(forReason reason: String) -> String {
        switch reason {
        case MonaryoError.FailureReason.networkError:
            return "App Store'a ulaşılamadı; bağlantıyı denetleyip yeniden deneyin."
        case MonaryoError.FailureReason.billingUnavailable:
            return "Bu cihazda satın alma yapılamıyor; ödeme kapalı ya da kısıtlı."
        case MonaryoError.FailureReason.featureNotSupported:
            return "Bu işlem cihazın işletim sistemi sürümünde desteklenmiyor."
        case MonaryoError.FailureReason.productNotAvailable:
            return "Ürün bu mağazada ya da bölgede satışta değil."
        case MonaryoError.FailureReason.offerNotEligible:
            return "Kullanıcı bu teklif için uygun değil."
        case MonaryoError.FailureReason.offerInvalid:
            return "Teklif tanımı ya da imzası geçersiz."
        case MonaryoError.FailureReason.notEntitled:
            return "Uygulamanın bu işlem için gereken yetkisi (entitlement) yok."
        case MonaryoError.FailureReason.developerError:
            return "Satın alma isteği geçersiz."
        default:
            return "App Store beklenmeyen bir hata verdi; daha sonra yeniden deneyin."
        }
    }

    // MARK: - Açıklamadan okuma

    /// Ham kodun en çok uzunluğu (sözleşme 3.6.1).
    static let maxStoreCodeLength = 80

    /// `MonaryoError.store` açıklamasının başındaki ham kod; açıklama bu SDK'nın biçiminde değilse `nil`.
    static func storeCode(inDescription description: String) -> String? {
        guard description.hasPrefix("["), let end = description.firstIndex(of: "]") else { return nil }
        let code = description[description.index(after: description.startIndex)..<end]
        guard !code.isEmpty, code.count <= maxStoreCodeLength, code.unicodeScalars.allSatisfy(isStoreCodeScalar) else {
            return nil
        }
        return String(code)
    }

    /// Boşluk ve `]` dışındaki yazdırılabilir ASCII; öteki karakterler `_` olur, fazlası kesilir.
    private static func sanitizeStoreCode(_ value: String) -> String {
        let scalars = value.unicodeScalars.prefix(maxStoreCodeLength).map { isStoreCodeScalar($0) ? Character($0) : "_" }
        return String(scalars)
    }

    private static func isStoreCodeScalar(_ scalar: Unicode.Scalar) -> Bool {
        (0x21...0x7E).contains(scalar.value) && scalar != "]" && scalar != "["
    }
}
