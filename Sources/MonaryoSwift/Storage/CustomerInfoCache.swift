import Foundation

/// Son başarılı `CustomerInfo` yanıtını cihazda saklar.
struct CustomerInfoCache: Sendable {
    static let storageKey = "com.monaryo.sdk.customerInfoCache"
    /// Önbellek ömrü: 5 dakika (sözleşme bölüm 7).
    static let timeToLive: TimeInterval = 5 * 60
    /// Bu süreden eski kayıtta hakların bitiş zamanı cihaz saatiyle denetlenir: 3 gün (sözleşme bölüm 7).
    static let entitlementGracePeriod: TimeInterval = 3 * 24 * 60 * 60

    struct Entry: Codable, Sendable {
        let appUserID: String
        let fetchedAt: Date
        let customerInfo: CustomerInfo
    }

    let store: any KeyValueStore

    /// Verilen kullanıcıya ait kayıt (yaşından bağımsız).
    func load(for appUserID: String) -> Entry? {
        guard let data = store.data(forKey: Self.storageKey),
              let entry = try? JSONDecoder().decode(Entry.self, from: data),
              entry.appUserID == appUserID
        else {
            return nil
        }
        return entry
    }

    func save(_ customerInfo: CustomerInfo, for appUserID: String, at date: Date) {
        let entry = Entry(appUserID: appUserID, fetchedAt: date, customerInfo: customerInfo)
        guard let data = try? JSONEncoder().encode(entry) else { return }
        store.set(data, forKey: Self.storageKey)
    }

    func clear() {
        store.removeValue(forKey: Self.storageKey)
    }

    /// Kaydın bugünkü değeri. Kayıt üç günden eskiyse süresi dolmuş haklar etkin sayılmaz; aksi halde ağa hiç çıkmayan
    /// cihazda bitmiş bir abonelik süresiz açık kalır. Daha yeni kayıtta sunucunun hesabı geçerlidir.
    static func customerInfo(of entry: Entry, now: Date) -> CustomerInfo {
        guard now.timeIntervalSince(entry.fetchedAt) > entitlementGracePeriod else { return entry.customerInfo }
        return entry.customerInfo.deactivatingExpiredEntitlements(at: now)
    }

    static func isFresh(_ entry: Entry, now: Date) -> Bool {
        let age = now.timeIntervalSince(entry.fetchedAt)
        return age >= 0 && age < timeToLive
    }
}
