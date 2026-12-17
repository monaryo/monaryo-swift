import Foundation

/// `CustomerInfo` değişikliklerini birden çok `AsyncStream` dinleyicisine dağıtır.
///
/// Abonelik eşzamanlı yapılmalıdır (akış oluşturulduğu anda kaydolur), bu yüzden aktör yerine
/// kilit kullanılır.
final class CustomerInfoBroadcaster: @unchecked Sendable {
    private let lock = NSLock()
    private var continuations: [UUID: AsyncStream<CustomerInfo>.Continuation] = [:]
    private var lastValue: CustomerInfo?

    /// Yeni bir dinleyici akışı. Bilinen son değer varsa hemen iletilir.
    func makeStream() -> AsyncStream<CustomerInfo> {
        let (stream, continuation) = AsyncStream<CustomerInfo>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let id = UUID()
        lock.lock()
        continuations[id] = continuation
        let current = lastValue
        lock.unlock()

        continuation.onTermination = { [weak self] _ in
            self?.remove(id)
        }
        if let current {
            continuation.yield(current)
        }
        return stream
    }

    /// İçerik değiştiyse tüm dinleyicilere iletir.
    func publish(_ value: CustomerInfo) {
        lock.lock()
        if let lastValue, lastValue.hasSameContent(as: value) {
            self.lastValue = value
            lock.unlock()
            return
        }
        lastValue = value
        let targets = Array(continuations.values)
        lock.unlock()

        for continuation in targets {
            continuation.yield(value)
        }
    }

    /// Kullanıcı değiştiğinde son değeri unutur.
    func reset() {
        lock.lock()
        lastValue = nil
        lock.unlock()
    }

    func finishAll() {
        lock.lock()
        let targets = Array(continuations.values)
        continuations.removeAll()
        lock.unlock()
        for continuation in targets {
            continuation.finish()
        }
    }

    private func remove(_ id: UUID) {
        lock.lock()
        continuations[id] = nil
        lock.unlock()
    }
}
