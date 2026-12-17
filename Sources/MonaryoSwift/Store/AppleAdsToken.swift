import Foundation
#if canImport(AdServices)
import AdServices
#endif

/// AdServices ilişkilendirme jetonu. Jeton 24 saat geçerlidir; yalnız uygulama istediğinde üretilir ve günlüğe yazılmaz.
enum AppleAdsToken {
    @Sendable static func fetch() throws -> String {
        #if canImport(AdServices)
        do {
            return try AAAttribution.attributionToken()
        } catch {
            let code = (error as NSError).code
            throw MonaryoError.client(.init(
                code: .appleAdsUnavailable,
                message: "AdServices jetonu alınamadı (AAAttributionError \(code)); sonra yeniden deneyin."
            ))
        }
        #else
        throw MonaryoError.client(.init(code: .appleAdsUnavailable, message: "AdServices bu platformda yok."))
        #endif
    }
}
