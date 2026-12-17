import CryptoKit
import Foundation

/// Satın almayı aboneye bağlayan StoreKit `appAccountToken` değeri (sözleşme 7.6).
///
/// Sunucu aynı kuralı uyguladığı için uygulama dışında tamamlanan satın almalar (teklif kodu, App Store'dan başlatılan
/// satın alma, onay bekleyen ödeme) mağaza bildirimiyle doğru aboneye yazılır.
enum AppAccountToken {
    /// `appUserID`'nin (UTF-8) SHA-256 özetinin ilk 16 baytından UUID üretir: 7. baytın üst dört biti `0101` (sürüm 5),
    /// 9. baytın üst iki biti `10` (RFC 4122 varyantı) yapılır.
    static func derive(appUserID: String) -> UUID {
        var bytes = Array(SHA256.hash(data: Data(appUserID.utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]
        ))
    }
}
