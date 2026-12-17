import Foundation

/// Kalıcı anahtar-değer deposu soyutlaması (varsayılan: `UserDefaults`).
protocol KeyValueStore: Sendable {
    func string(forKey key: String) -> String?
    func data(forKey key: String) -> Data?
    func set(_ value: String, forKey key: String)
    func set(_ value: Data, forKey key: String)
    func removeValue(forKey key: String)
}

/// `UserDefaults` tabanlı depo. `UserDefaults` iş parçacığı güvenlidir.
final class UserDefaultsStore: KeyValueStore, @unchecked Sendable {
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func string(forKey key: String) -> String? { defaults.string(forKey: key) }
    func data(forKey key: String) -> Data? { defaults.data(forKey: key) }
    func set(_ value: String, forKey key: String) { defaults.set(value, forKey: key) }
    func set(_ value: Data, forKey key: String) { defaults.set(value, forKey: key) }
    func removeValue(forKey key: String) { defaults.removeObject(forKey: key) }
}
