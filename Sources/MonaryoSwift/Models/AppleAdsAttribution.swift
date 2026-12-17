import Foundation

/// Apple Ads ilişkilendirme isteğinin durumu (sözleşme 3.15).
public enum AppleAdsAttributionStatus: String, Sendable, Codable, Hashable {
    /// Sunucu kaydı Apple'dan okuyacak; sonuç abonenin `$appleAds…` özniteliklerine yazılır.
    case pending
    /// İndirme bir Apple Ads reklamından geldi.
    case attributed
    /// İndirme bir Apple Ads reklamına bağlanmadı.
    case notAttributed = "not_attributed"
    /// Bu SDK sürümünün tanımadığı bir değer.
    case unknown

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = AppleAdsAttributionStatus(rawValue: raw) ?? .unknown
    }
}
