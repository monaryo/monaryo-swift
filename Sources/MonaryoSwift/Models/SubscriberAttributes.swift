import Foundation

/// Rezerve abone öznitelik anahtarları (sözleşme bölüm 3.5).
public enum SubscriberAttributeKey {
    public static let email = "$email"
    public static let displayName = "$displayName"
    public static let phoneNumber = "$phoneNumber"
    public static let apnsTokens = "$apnsTokens"
    public static let fcmTokens = "$fcmTokens"
    public static let idfa = "$idfa"
    public static let idfv = "$idfv"
    public static let gpsAdId = "$gpsAdId"
    public static let attConsentStatus = "$attConsentStatus"
    /// Satın alma bilgisinin iade incelemesi için Apple ile paylaşılmasına izin: `"true"` ya da `"false"`.
    public static let refundDataConsent = "$refundDataConsent"

    /// İstemcinin gönderebileceği bütün rezerve anahtarlar. `$ip` bu listede yoktur; SDK onu göndermez.
    public static let reserved: Set<String> = [
        email, displayName, phoneNumber, apnsTokens, fcmTokens, idfa, idfv, gpsAdId, attConsentStatus,
        refundDataConsent,
    ]
}

/// App Tracking Transparency izin durumu (`$attConsentStatus` değerleri).
public enum AttConsentStatus: String, Sendable, CaseIterable {
    case notDetermined
    case restricted
    case denied
    case authorized
}

/// `setAttributes` sonucu (`POST /sdk/v1/subscribers/{appUserId}/attributes` yanıtı).
public struct SetAttributesResult: Decodable, Sendable, Equatable {
    /// Yazılan (eklenen ya da değiştirilen) öznitelik sayısı.
    public let updated: Int
    /// Silinen öznitelik sayısı.
    public let deleted: Int
    /// Sunucunun saklamadığı anahtarlar (ör. `$ip`).
    public let ignored: [String]

    public init(updated: Int, deleted: Int, ignored: [String]) {
        self.updated = updated
        self.deleted = deleted
        self.ignored = ignored
    }

    enum CodingKeys: String, CodingKey {
        case updated, deleted, ignored
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        updated = try c.decode(Int.self, forKey: .updated)
        deleted = try c.decode(Int.self, forKey: .deleted)
        ignored = try c.decodeIfPresent([String].self, forKey: .ignored) ?? []
    }
}
