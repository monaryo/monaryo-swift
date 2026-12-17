import Foundation

/// Son başarılı `/offerings` yanıtını (paywall belgesiyle) yerleşim başına cihazda saklar; ağ yoksa teklifler ve
/// paywall buradan çizilir (sözleşme 3.4.1).
struct OfferingsCache: Sendable {
    /// Yerleşimsiz isteğin kaydı; yerleşim kayıtlarının anahtarı bunun sonuna eklenir.
    static let storageKey = "com.monaryo.sdk.offeringsCache"
    static let placementsKey = "com.monaryo.sdk.offeringsCache.placements"
    /// Saklanan en çok yerleşim; aşılırsa en uzun süredir yenilenmeyen silinir.
    static let maxPlacements = 20

    struct Entry: Codable, Sendable {
        let appUserID: String
        let fetchedAt: Date
        let response: OfferingsResponse
    }

    let store: any KeyValueStore

    /// Verilen kullanıcıya ait kayıt (yaşından bağımsız). Deney ataması kullanıcıya özgü olduğundan
    /// başka kullanıcının kaydı döndürülmez.
    func load(for appUserID: String, placement: String? = nil) -> Entry? {
        guard let data = store.data(forKey: Self.key(for: placement)),
              let entry = try? JSONDecoder().decode(Entry.self, from: data),
              entry.appUserID == appUserID
        else {
            return nil
        }
        return entry
    }

    func save(_ response: OfferingsResponse, for appUserID: String, placement: String? = nil, at date: Date) {
        let entry = Entry(appUserID: appUserID, fetchedAt: date, response: response)
        guard let data = try? JSONEncoder().encode(entry) else { return }
        store.set(data, forKey: Self.key(for: placement))
        guard let placement else { return }
        var placements = self.placements.filter { $0 != placement } + [placement]
        while placements.count > Self.maxPlacements {
            store.removeValue(forKey: Self.key(for: placements.removeFirst()))
        }
        if let index = try? JSONEncoder().encode(placements) {
            store.set(index, forKey: Self.placementsKey)
        }
    }

    func clear() {
        placements.forEach { store.removeValue(forKey: Self.key(for: $0)) }
        store.removeValue(forKey: Self.placementsKey)
        store.removeValue(forKey: Self.storageKey)
    }

    /// Kaydı bulunan yerleşimler, en eskiden en yeniye.
    private var placements: [String] {
        store.data(forKey: Self.placementsKey).flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? []
    }

    private static func key(for placement: String?) -> String {
        placement.map { "\(storageKey).placement.\($0)" } ?? storageKey
    }
}
