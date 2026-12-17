import Foundation

// Paywall'un çizimden bağımsız davranışları (contracts/paywall-v1.json, SDK 1.4.0): geri sayım, koşullu görünürlük, özel
// değişkenler ve çıkış teklifi sıklığı. Kurallar ve saklama anahtarları JS SDK'sındaki paywall-blocks.ts ile aynıdır.

// MARK: - Geri sayım

struct PaywallCountdownState: Sendable, Equatable {
    let remainingSeconds: Int
    let ended: Bool
    /// Ekrandaki saniyenin değişeceği ana kadar geçecek süre.
    let nextTick: TimeInterval

    static let ended = PaywallCountdownState(remainingSeconds: 0, ended: true, nextTick: 0)

    static func between(_ now: Date, _ endsAt: Date) -> PaywallCountdownState {
        let interval = endsAt.timeIntervalSince(now)
        guard interval > 0 else { return .ended }
        let seconds = interval.rounded(.up)
        return PaywallCountdownState(remainingSeconds: Int(seconds), ended: false, nextTick: interval - (seconds - 1))
    }

    /// Kalan süre: `1 gün 03:12:45`. Saat bölümü sağdan sola metinde de soldan sağa kalır.
    func formatted(locale: Locale) -> String {
        let seconds = max(0, remainingSeconds)
        let days = seconds / 86_400
        let clock = String(
            format: "\u{2066}%02d:%02d:%02d\u{2069}",
            locale: Locale(identifier: "en_US_POSIX"),
            seconds % 86_400 / 3_600, seconds % 3_600 / 60, seconds % 60
        )
        guard days > 0 else { return clock }
        return "\(PaywallPlaceholderValues.localizedDuration(SubscriptionPeriodInfo(value: days, unit: .day), locale: locale)) \(clock)"
    }
}

/// Geri sayım başlangıcı ve çıkış teklifi gösterimi cihazda; oturum sınırı ve özel değişkenler bellekte tutulur.
final class PaywallStateStore: @unchecked Sendable {
    private static let countdownKey = "monaryo.paywall.countdown."
    private static let exitKey = "monaryo.paywall.exit."
    private static let endedMarker = "ended"

    private let store: any KeyValueStore
    private let now: @Sendable () -> Date
    private let lock = NSLock()
    private var exitOffersThisSession: Set<String> = []
    private var currentVariables: [String: String] = [:]

    init(store: any KeyValueStore, now: @escaping @Sendable () -> Date) {
        self.store = store
        self.now = now
    }

    /// `Monaryo.setPaywallVariables(_:)` ile verilen, düz metne indirgenmiş değerler.
    var variables: [String: String] {
        get { lock.withLock { currentVariables } }
        set { lock.withLock { currentVariables = newValue } }
    }

    /// Sayacın anlık durumu. Süreli sayacın başlangıcı ilk çağrıda yazılır; bitince "bitti" işareti yazılır ve cihaz saati geri
    /// alınsa da belge yeniden yayınlansa da sayaç bir daha başlamaz.
    func readCountdown(_ component: PaywallCountdownComponent, paywallID: String) -> PaywallCountdownState {
        let now = now()
        switch component.schedule {
        case .until(let endsAt):
            return .between(now, endsAt)
        case .duration(let seconds, let id):
            let key = "\(Self.countdownKey)\(paywallID).\(id)"
            let stored = store.string(forKey: key)
            if stored == Self.endedMarker { return .ended }
            let start: Date
            if let stored, let milliseconds = Int64(stored) {
                start = Date(timeIntervalSince1970: Double(milliseconds) / 1000)
            } else {
                start = now
                store.set(Self.milliseconds(now), forKey: key)
            }
            // Saat geri alınmışsa geçen süre sıfır sayılır; sayaç tam süreden uzun görünmez.
            let state = PaywallCountdownState.between(now, min(start, now).addingTimeInterval(TimeInterval(seconds)))
            if state.ended { store.set(Self.endedMarker, forKey: key) }
            return state
        }
    }

    func canShowExitOffer(_ frequency: PaywallExitOffer.Frequency, paywallID: String) -> Bool {
        guard !lock.withLock({ exitOffersThisSession.contains(paywallID) }) else { return false }
        switch frequency {
        case .session:
            return true
        case .days(let days):
            guard let last = store.string(forKey: Self.exitKey + paywallID).flatMap({ Int64($0) }) else { return true }
            return now().timeIntervalSince1970 * 1000 - Double(last) >= Double(days) * 86_400_000
        }
    }

    func markExitOfferShown(paywallID: String) {
        _ = lock.withLock { exitOffersThisSession.insert(paywallID) }
        store.set(Self.milliseconds(now()), forKey: Self.exitKey + paywallID)
    }

    private static func milliseconds(_ date: Date) -> String {
        String(Int64(date.timeIntervalSince1970 * 1000))
    }
}

// MARK: - Özel değişkenler

/// Uygulamanın verdiği değişkenlerin düz metne indirgenmesi.
enum PaywallVariables {
    private static let maxLength = 200
    private static let nameStart = Set("abcdefghijklmnopqrstuvwxyz")
    private static let nameCharacters = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_")

    static func isValidName(_ name: String) -> Bool {
        guard let first = name.first, nameStart.contains(first), name.count <= 32 else { return false }
        return name.allSatisfy(nameCharacters.contains)
    }

    /// Adı geçersiz ya da değeri boş olan atlanır.
    static func sanitize(_ variables: [String: String]) -> [String: String] {
        var result: [String: String] = [:]
        for (name, value) in variables where isValidName(name) {
            let text = plainText(value)
            if !text.isEmpty { result[name] = text }
        }
        return result
    }

    /// Denetim, satır/paragraf ayracı ve yazı yönü karakterleri boşluğa iner: metnin geri kalanının görünümünü değiştirebilirler.
    private static func plainText(_ value: String) -> String {
        var scalars = String.UnicodeScalarView()
        var previousUnsafe = false
        for scalar in value.unicodeScalars {
            let unsafe = isUnsafe(scalar)
            if unsafe {
                if !previousUnsafe { scalars.append(" ") }
            } else {
                scalars.append(scalar)
            }
            previousUnsafe = unsafe
        }
        let trimmed = String(scalars).trimmingCharacters(in: .whitespacesAndNewlines)
        // Sınır, öbür SDK'lardaki gibi kod noktasıyla sayılır.
        return String(String.UnicodeScalarView(trimmed.unicodeScalars.prefix(maxLength)))
    }

    private static func isUnsafe(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x00...0x1F, 0x7F...0x9F, 0x61C, 0x200E, 0x200F, 0x2028...0x202E, 0x2066...0x2069: return true
        default: return false
        }
    }
}

// MARK: - Koşullu görünürlük

/// Koşulların karşılaştırıldığı değerler; bilinmeyen değer `nil`dir.
struct PaywallConditionContext {
    #if os(macOS)
    static let platform = "macos"
    #else
    static let platform = "ios"
    #endif

    let trialEligible: Bool
    let packageID: String
    let tabID: String?
    /// Cihazın dil etiketi (ör. `pt-BR`).
    let language: String?
    let country: String?
    let countdownEnded: Bool?
    let variable: (String) -> String?

    func isVisible(_ visibility: PaywallVisibility?) -> Bool {
        guard let visibility else { return true }
        return visibility.matchesAny ? visibility.conditions.contains(where: holds) : visibility.conditions.allSatisfy(holds)
    }

    private func holds(_ condition: PaywallCondition) -> Bool {
        let actual: [String?]
        switch condition.field {
        case "trial": actual = [trialEligible ? "eligible" : "ineligible"]
        case "package": actual = [packageID]
        case "tab": actual = [tabID]
        case "platform": actual = [Self.platform]
        case "language": actual = [language, language?.split(separator: "-").first.map(String.init)]
        case "country": actual = [country]
        case "countdown": actual = [countdownEnded.map { $0 ? "ended" : "active" }]
        case "variable": actual = [condition.name.flatMap(variable)]
        default: return false
        }
        let known = actual.compactMap { $0?.lowercased() }.filter { !$0.isEmpty }
        let matches = condition.values.contains { known.contains($0.lowercased()) }
        switch condition.operator {
        case "in": return matches
        case "not_in": return !matches
        default: return false
        }
    }
}

// MARK: - Bağlı teklifler

/// Paywall belgesinin başvurduğu öteki teklifleri (geri sayım bitişi, çıkış teklifi) mağaza ürünleriyle eşleşmiş tekliflere
/// bağlar.
enum PaywallOfferingLinker {
    private struct RawExitOffer: Decodable {
        struct Frequency: Decodable {
            let type: String
            let days: Int?
        }

        struct Paywall: Decodable {
            let id: String
            let version: Int
            let document: JSONValue
        }

        let offeringId: String
        let frequency: Frequency
        /// İkinci ekranın ayrı belgesi; yoksa ana paywall'un belgesi kullanılır.
        let paywall: Paywall?
    }

    /// - Parameter exitOffers: Teklif kimliği → sunucunun `paywall.exitOffer` alanı.
    static func link(_ offerings: [String: Offering], exitOffers: [String: JSONValue]) -> [String: Offering] {
        offerings.mapValues { offering in
            guard let paywall = offering.paywall else { return offering }
            return Offering(
                identifier: offering.identifier,
                serverDescription: offering.serverDescription,
                metadata: offering.metadata,
                availablePackages: offering.availablePackages,
                paywall: link(paywall, ownID: offering.identifier, exitOffer: exitOffers[offering.identifier], offerings: offerings)
            )
        }
    }

    private static func link(_ paywall: PaywallInfo, ownID: String, exitOffer: JSONValue?, offerings: [String: Offering]) -> PaywallInfo {
        PaywallInfo(
            id: paywall.id,
            version: paywall.version,
            experimentId: paywall.experimentId,
            variant: paywall.variant,
            placement: paywall.placement,
            rawDocument: paywall.rawDocument,
            linkedOfferings: linkedOfferings(of: paywall.rawDocument, ownID: ownID, offerings: offerings),
            exitOffer: exitOffer.flatMap { makeExitOffer($0, main: paywall, offerings: offerings) }
        )
    }

    private static func makeExitOffer(_ value: JSONValue, main: PaywallInfo, offerings: [String: Offering]) -> PaywallExitOffer? {
        guard let data = try? JSONEncoder().encode(value),
              let raw = try? JSONDecoder().decode(RawExitOffer.self, from: data),
              let target = bare(raw.offeringId, in: offerings)
        else { return nil }
        let frequency: PaywallExitOffer.Frequency
        switch (raw.frequency.type, raw.frequency.days) {
        case ("session", _): frequency = .session
        case ("days", let days?) where days >= 1: frequency = .days(days)
        // Tanınmayan sıklıkta sınır bilinemeyeceğinden ikinci ekran hiç gösterilmez.
        default: return nil
        }
        let document = raw.paywall?.document ?? main.rawDocument
        // Çıkış ekranı deneyin parçası değildir; deney bilgisi taşımaz ve ikinci bir çıkış teklifi açmaz.
        let shown = PaywallInfo(
            id: raw.paywall?.id ?? main.id,
            version: raw.paywall?.version ?? main.version,
            experimentId: nil,
            variant: nil,
            placement: main.placement,
            rawDocument: document,
            linkedOfferings: linkedOfferings(of: document, ownID: target.identifier, offerings: offerings)
        )
        return PaywallExitOffer(offering: target.with(paywall: shown), frequency: frequency)
    }

    /// Bağlanan teklifler paywall'sız kopyadır; nesne ağacında döngü oluşmaz.
    private static func bare(_ identifier: String, in offerings: [String: Offering]) -> Offering? {
        guard let offering = offerings[identifier], !offering.availablePackages.isEmpty else { return nil }
        return offering.with(paywall: nil)
    }

    private static func linkedOfferings(of document: JSONValue, ownID: String, offerings: [String: Offering]) -> [String: Offering] {
        guard case .object(let root) = document, case .array(let components)? = root["components"] else { return [:] }
        for case .object(let component) in components where component["type"]?.stringValue == "countdown" {
            guard component["onEnd"]?.stringValue == "offering", let identifier = component["offeringId"]?.stringValue,
                  identifier != ownID, let linked = bare(identifier, in: offerings)
            else { return [:] }
            return [identifier: linked]
        }
        return [:]
    }
}
