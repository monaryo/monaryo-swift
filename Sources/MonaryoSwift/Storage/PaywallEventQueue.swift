import Foundation

/// Gönderilmeyi bekleyen paywall ve akış olaylarının kalıcı kuyruğu (sözleşme 3.6, 3.13.2).
///
/// En çok 100 olay tutulur; dolduğunda en eski olay düşer. Tüm erişim `MonaryoCore` aktöründen
/// yapıldığı için ek kilit gerekmez.
struct PaywallEventQueue: Sendable {
    static let storageKey = "com.monaryo.sdk.paywallEventQueue"
    static let maxCount = 100

    let store: any KeyValueStore

    /// Kuyruktaki olaylar (eskiden yeniye).
    func load() -> [PaywallEventPayload] {
        guard let data = store.data(forKey: Self.storageKey),
              let events = try? JSONDecoder().decode([PaywallEventPayload].self, from: data)
        else {
            return []
        }
        return events
    }

    /// Olayı sona ekler; aynı kimlik zaten varsa eklemez. Sınır aşılırsa en eskiler düşer.
    func append(_ event: PaywallEventPayload) {
        var events = load()
        guard !events.contains(where: { $0.id == event.id }) else { return }
        events.append(event)
        if events.count > Self.maxCount {
            events.removeFirst(events.count - Self.maxCount)
        }
        save(events)
    }

    /// Verilen kimlikteki olayları kuyruktan siler.
    func remove(ids: Set<String>) {
        let remaining = load().filter { !ids.contains($0.id) }
        save(remaining)
    }

    private func save(_ events: [PaywallEventPayload]) {
        if events.isEmpty {
            store.removeValue(forKey: Self.storageKey)
            return
        }
        guard let data = try? JSONEncoder().encode(events) else { return }
        store.set(data, forKey: Self.storageKey)
    }
}
