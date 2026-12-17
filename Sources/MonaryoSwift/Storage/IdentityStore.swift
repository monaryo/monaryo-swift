import Foundation

/// Geçerli `appUserID` değerini cihazda kalıcı olarak saklar.
struct IdentityStore: Sendable {
    static let storageKey = "com.monaryo.sdk.appUserID"
    static let anonymousPrefix = "$anon:"

    let store: any KeyValueStore

    /// Kayıtlı kimlik; yoksa ya da bozuksa `nil`.
    func load() -> String? {
        guard let value = store.string(forKey: Self.storageKey), Validation.isValidAppUserID(value) else {
            return nil
        }
        return value
    }

    func save(_ appUserID: String) {
        store.set(appUserID, forKey: Self.storageKey)
    }

    /// `$anon:<uuid-v4>` biçiminde yeni anonim kimlik üretir.
    static func makeAnonymousID() -> String {
        anonymousPrefix + UUID().uuidString.lowercased()
    }

    static func isAnonymous(_ appUserID: String) -> Bool {
        appUserID.hasPrefix(anonymousPrefix)
    }
}
