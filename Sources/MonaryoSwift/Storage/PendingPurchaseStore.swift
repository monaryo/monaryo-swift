import Foundation

/// Onay bekleyen satın almaların (Ask to Buy, SCA) kalıcı kaydı.
///
/// Ödeme sonradan `Transaction.updates` ile tamamlandığında `purchase_completed` olayı, satın almanın başladığı
/// paket ve paywall bilgisiyle gönderilebilsin diye tutulur (sözleşme 3.6.1). Uygulama arada kapanabileceği için
/// kalıcıdır. Tüm erişim `MonaryoCore` aktöründen yapıldığı için ek kilit gerekmez.
struct PendingPurchaseStore: Sendable {
    struct Entry: Codable, Equatable {
        let productId: String
        let context: PurchaseAttemptContext
        let createdAt: Date
    }

    static let storageKey = "com.monaryo.sdk.pendingPurchases"
    static let maxCount = 20
    /// Apple onay isteklerini 24 saatte düşürür; bu süreden eski kayıt başka bir işleme (ör. yenilemeye) yazılmasın
    /// diye yok sayılır.
    static let maxAge: TimeInterval = 7 * 24 * 60 * 60

    let store: any KeyValueStore

    func load() -> [Entry] {
        guard let data = store.data(forKey: Self.storageKey),
              let entries = try? JSONDecoder().decode([Entry].self, from: data)
        else {
            return []
        }
        return entries
    }

    /// Ürünün bekleyen kaydını yazar; aynı ürünün eski kaydı yenisiyle değişir.
    func save(productID: String, context: PurchaseAttemptContext, at date: Date) {
        var entries = load().filter { $0.productId != productID }
        entries.append(Entry(productId: productID, context: context, createdAt: date))
        if entries.count > Self.maxCount {
            entries.removeFirst(entries.count - Self.maxCount)
        }
        write(entries)
    }

    /// Ürünün bekleyen kaydını siler ve süresi geçmemişse bağlamını döndürür.
    @discardableResult
    func take(productID: String, at date: Date) -> PurchaseAttemptContext? {
        let entries = load()
        guard let entry = entries.first(where: { $0.productId == productID }) else { return nil }
        write(entries.filter { $0.productId != productID })
        let age = date.timeIntervalSince(entry.createdAt)
        return age <= Self.maxAge ? entry.context : nil
    }

    private func write(_ entries: [Entry]) {
        if entries.isEmpty {
            store.removeValue(forKey: Self.storageKey)
            return
        }
        guard let data = try? JSONEncoder().encode(entries) else { return }
        store.set(data, forKey: Self.storageKey)
    }
}
