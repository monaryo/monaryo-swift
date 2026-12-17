import Foundation

/// Deney hedef kitlesi ve olaylar için cihaz bilgileri (sözleşme 3.4.1 ve 3.6).
struct DeviceContext: Sendable, Equatable {
    /// Cihaz bölgesi, ISO 3166-1 alpha-2 (ör. `TR`); bilinmiyorsa `nil`.
    var countryCode: String?
    /// Uygulama sürümü (`CFBundleShortVersionString`); bilinmiyorsa `nil`.
    var appVersion: String?
    /// Cihazın birincil dil etiketi, BCP 47 (ör. `tr-TR`); bilinmiyorsa `nil`.
    var preferredLanguage: String?

    static let empty = DeviceContext(countryCode: nil, appVersion: nil, preferredLanguage: nil)

    /// Çalışan uygulamanın ve cihazın değerleri.
    static func current(bundle: Bundle = .main, locale: Locale = .current) -> DeviceContext {
        let region: String?
        if #available(iOS 16, macOS 13, *) {
            region = locale.region?.identifier
        } else {
            region = locale.regionCode
        }
        let version = (bundle.infoDictionary?["CFBundleShortVersionString"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return DeviceContext(
            countryCode: normalizedCountry(region),
            appVersion: (version?.isEmpty ?? true) ? nil : version,
            preferredLanguage: Locale.preferredLanguages.first.map(normalizedLanguageTag)
        )
    }

    /// Yalnız iki harfli bölge kodları kabul edilir (ör. `001` gibi sayısal bölgeler gönderilmez).
    static func normalizedCountry(_ value: String?) -> String? {
        guard let value else { return nil }
        let upper = value.uppercased()
        guard upper.count == 2, upper.unicodeScalars.allSatisfy({ ("A"..."Z").contains($0) }) else { return nil }
        return upper
    }

    /// `pt_BR` gibi alt çizgili etiketleri BCP 47 biçimine (`pt-BR`) çevirir.
    static func normalizedLanguageTag(_ value: String) -> String {
        value.replacingOccurrences(of: "_", with: "-")
    }
}
