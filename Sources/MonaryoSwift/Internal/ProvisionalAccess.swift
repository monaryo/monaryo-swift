import Foundation

/// İmzalı `/offerings` yanıtıyla önceden gelen ürün → hak eşlemesi (sözleşme 3.4.4). Eşlemede olmayan ürün cihazda hak açmaz.
struct ProductEntitlementMap: Codable, Sendable, Equatable {
    struct Product: Codable, Sendable, Equatable {
        let store: String
        let productId: String
        let entitlements: [String]
        /// Süreli tek seferlik ürünün, en uzun geçici süreden kısa olan erişim süresi.
        let accessSeconds: Double?
    }

    let environment: String
    let maxAccessSeconds: Double
    let products: [Product]

    private enum CodingKeys: String, CodingKey { case environment, maxAccessSeconds, products }

    /// Tanınmayan biçim boş eşlemedir: hak açmaz ve teklifleri bozmaz.
    init(from decoder: Decoder) throws {
        let container = try? decoder.container(keyedBy: CodingKeys.self)
        environment = container.flatMap { try? $0.decode(String.self, forKey: .environment) } ?? ""
        maxAccessSeconds = container.flatMap { try? $0.decode(Double.self, forKey: .maxAccessSeconds) } ?? 0
        products = container.flatMap { try? $0.decode([Product].self, forKey: .products) } ?? []
    }
}

/// Satın alma bildiriminin işlem dışındaki alanları. Geçici hakla birlikte saklanır: yineleme aynı `Idempotency-Key` ile
/// farklı gövde göndermemelidir.
struct PurchaseReport: Codable, Sendable, Equatable {
    var offeringId: String?
    var priceMicros: Int64?
    var currency: String?

    static let empty = PurchaseReport()
}

/// Sunucuya ulaşılamazken cihazda doğrulanan bir işlemin açtığı süreli hak (sözleşme 7.7).
struct ProvisionalGrant: Codable, Sendable, Equatable {
    let transactionId: String
    let productId: String
    let entitlements: [String]
    let isSandbox: Bool
    let purchasedAt: Date
    let expiresAt: Date
    let report: PurchaseReport
}

/// Geçici hakların kuralları ve kalıcı kaydı. Tüm erişim `MonaryoCore` aktöründen yapıldığı için ek kilit gerekmez.
struct ProvisionalAccess: Sendable {
    static let mapKey = "com.monaryo.sdk.productEntitlements"
    static let stateKey = "com.monaryo.sdk.provisionalAccess"
    /// Sunucu daha uzununu bildirse de aşılmayan süre: 3 gün.
    static let maxDuration: TimeInterval = 3 * 24 * 60 * 60
    static let maxGrants = 20
    static let maxRejected = 50
    /// Cihaz saatinin en ileri değeri bu aralıkla yazılır; her okumada depoya yazılmaz.
    static let clockWriteInterval: TimeInterval = 60

    private struct State: Codable {
        var appUserId = ""
        var grants: [ProvisionalGrant] = []
        /// Sunucunun açıkça reddettiği işlemler; sunucu sonra kapansa da hak açmaz.
        var rejected: [String] = []
        var latestClock: Date?
    }

    let isEnabled: Bool
    let store: any KeyValueStore

    // MARK: - Eşleme

    /// Yalnız imzası doğrulanan yanıtla çağrılır; alan yoksa eski eşleme silinir.
    func saveMap(_ map: ProductEntitlementMap?) {
        guard isEnabled else { return }
        guard let map, let data = try? JSONEncoder().encode(map) else {
            store.removeValue(forKey: Self.mapKey)
            return
        }
        store.set(data, forKey: Self.mapKey)
    }

    private var map: ProductEntitlementMap? {
        store.data(forKey: Self.mapKey).flatMap { try? JSONDecoder().decode(ProductEntitlementMap.self, from: $0) }
    }

    // MARK: - Haklar

    func grant(transactionID: String, for appUserID: String) -> ProvisionalGrant? {
        grants(for: appUserID).first { $0.transactionId == transactionID }
    }

    func activeGrants(for appUserID: String, now: Date) -> [ProvisionalGrant] {
        let grants = grants(for: appUserID)
        guard !grants.isEmpty else { return [] }
        let date = effectiveDate(now)
        return grants.filter { $0.expiresAt > date }
    }

    private func grants(for appUserID: String) -> [ProvisionalGrant] {
        guard isEnabled else { return [] }
        let state = load()
        return state.appUserId == appUserID ? state.grants : []
    }

    /// İşlem koşulları sağlıyorsa süreli hak açar. Aynı işlemin hakkı uzamaz: bitiş, mağazanın imzaladığı satın alma anından
    /// hesaplanır.
    ///
    /// - Returns: İşlemin şu anda etkin bir geçici hakkı varsa `true`.
    func open(_ transaction: StoreTransaction, for appUserID: String, report: PurchaseReport, now: Date) -> Bool {
        guard isEnabled, let details = transaction.verifiedDetails else { return false }
        let date = effectiveDate(now)
        var state = load()
        if state.appUserId != appUserID {
            state.appUserId = appUserID
            state.grants = []
        }
        if let existing = state.grants.first(where: { $0.transactionId == transaction.id }) {
            return existing.expiresAt > date
        }
        guard !details.isConsumable, details.revokedAt == nil, !details.isUpgraded,
              details.appAccountToken == AppAccountToken.derive(appUserID: appUserID),
              !state.rejected.contains(transaction.id),
              let map, details.environment.rawValue == map.environment,
              let product = map.products.first(where: { $0.store == Store.apple.rawValue && $0.productId == transaction.productID }),
              !product.entitlements.isEmpty
        else { return false }

        let window = min(map.maxAccessSeconds, Self.maxDuration)
        var expiresAt = min(details.purchasedAt.addingTimeInterval(min(window, product.accessSeconds ?? window)), date.addingTimeInterval(window))
        if let storeExpiry = details.expiresAt { expiresAt = min(expiresAt, storeExpiry) }
        guard expiresAt > date else { return false }

        state.grants.append(ProvisionalGrant(
            transactionId: transaction.id,
            productId: transaction.productID,
            entitlements: product.entitlements,
            isSandbox: details.environment == .sandbox,
            purchasedAt: details.purchasedAt,
            expiresAt: expiresAt,
            report: report
        ))
        state.grants = state.grants.suffix(Self.maxGrants)
        save(state)
        return true
    }

    /// Sunucu işlemi yanıtladı ya da mağaza geri aldı: geçici hak biter.
    @discardableResult
    func close(transactionID: String, rejected: Bool = false) -> Bool {
        guard isEnabled else { return false }
        var state = load()
        let count = state.grants.count
        state.grants.removeAll { $0.transactionId == transactionID }
        let closed = state.grants.count != count
        if rejected, !state.rejected.contains(transactionID) {
            state.rejected = (state.rejected + [transactionID]).suffix(Self.maxRejected)
        } else if !closed {
            return false
        }
        save(state)
        return closed
    }

    /// Kullanıcı değişti. Anonim kullanıcı giriş yaptıysa hakları yeni kimliğe geçer, öteki durumda silinir.
    func switchUser(to appUserID: String, keepsGrants: Bool) {
        guard isEnabled else { return }
        var state = load()
        guard !state.grants.isEmpty else { return }
        state.appUserId = appUserID
        if !keepsGrants { state.grants = [] }
        save(state)
    }

    // MARK: - CustomerInfo

    /// Etkin geçici hakları sunucunun bilgisine ekler. Sunucuda etkin olan hak değişmez.
    func apply(to info: CustomerInfo, for appUserID: String, now: Date) -> CustomerInfo {
        var copy = info
        var changed = false
        for grant in activeGrants(for: appUserID, now: now) {
            for identifier in grant.entitlements {
                if let current = copy.entitlements[identifier], current.isActive,
                   !current.isProvisional || (current.expiresAt ?? .distantFuture) >= grant.expiresAt {
                    continue
                }
                copy.entitlements[identifier] = EntitlementInfo(provisional: identifier, grant: grant)
                changed = true
            }
        }
        // Geçici hak sunucunun imzasını taşımaz; başarısız doğrulama ise gizlenmez.
        if changed, copy.verification == .verified { copy.verification = .notRequested }
        return copy
    }

    // MARK: - Depo

    /// Cihaz saati geri alınırsa süre yeniden başlamasın diye görülen en ileri an kullanılır.
    private func effectiveDate(_ now: Date) -> Date {
        var state = load()
        let latest = state.latestClock ?? .distantPast
        if now.timeIntervalSince(latest) >= Self.clockWriteInterval {
            state.latestClock = now
            save(state)
        }
        return max(now, latest)
    }

    private func load() -> State {
        store.data(forKey: Self.stateKey).flatMap { try? JSONDecoder().decode(State.self, from: $0) } ?? State()
    }

    private func save(_ state: State) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        store.set(data, forKey: Self.stateKey)
    }
}

extension MonaryoError {
    /// Yalnız ağ hatası ve 5xx: sunucunun açık yanıtı (4xx, 429 dahil), imza ve çözümleme hatası geçici hak açmaz.
    var allowsProvisionalAccess: Bool {
        switch self {
        case .network: return true
        case .server(let error): return error.status >= 500
        default: return false
        }
    }

    /// Sunucu işlemi açıkça reddetti mi? 408 ve 429 işlem hakkında bir yanıt değildir.
    var rejectsTransaction: Bool {
        guard case .server(let error) = self else { return false }
        return (400..<500).contains(error.status) && error.status != 408 && error.status != 429
    }
}
