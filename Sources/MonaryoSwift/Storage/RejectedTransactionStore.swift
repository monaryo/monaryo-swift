import Foundation

/// Sunucunun kesin olarak reddettiği (408 ve 429 dışındaki 4xx) StoreKit işlemleri.
///
/// Reddedilen işlem bitirilmez (kullanıcının ödemesi mağazada kalsın), bu yüzden StoreKit onu her açılışta
/// `Transaction.unfinished` ile yeniden verir. Kayıt, aynı işlemin her açılışta sunucuya yeniden gönderilmesini önler;
/// `maxAge` dolunca işlem bir kez daha denenir. Tüm erişim `MonaryoCore` aktöründen yapıldığı için ek kilit gerekmez.
struct RejectedTransactionStore: Sendable {
    static let storageKey = "com.monaryo.sdk.rejectedTransactions"
    static let maxCount = 100
    static let maxAge: TimeInterval = 7 * 24 * 60 * 60

    let store: any KeyValueStore

    /// İşlem yakın zamanda reddedildi mi?
    func contains(_ transactionID: String, at date: Date) -> Bool {
        guard let rejectedAt = load()[transactionID] else { return false }
        return date.timeIntervalSince(rejectedAt) <= Self.maxAge
    }

    func add(_ transactionID: String, at date: Date) {
        var entries = load().filter { date.timeIntervalSince($0.value) <= Self.maxAge }
        entries[transactionID] = date
        if entries.count > Self.maxCount {
            for (key, _) in entries.sorted(by: { $0.value < $1.value }).prefix(entries.count - Self.maxCount) {
                entries[key] = nil
            }
        }
        guard let data = try? JSONEncoder().encode(entries) else { return }
        store.set(data, forKey: Self.storageKey)
    }

    private func load() -> [String: Date] {
        guard let data = store.data(forKey: Self.storageKey),
              let entries = try? JSONDecoder().decode([String: Date].self, from: data)
        else {
            return [:]
        }
        return entries
    }
}
