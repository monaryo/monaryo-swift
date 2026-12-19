/// SDK'nın yerleşik metinlerinin dilleri ve cihaz dil etiketinin bu dillere indirgenmesi.
enum SDKLanguage {
    static let fallback = "en"

    static let supported: Set<String> = [
        "tr", "en", "de", "fr", "es", "pt", "it", "ar", "ru", "ja",
        "he", "nl", "pl", "uk", "ro", "cs", "hu", "el", "bg", "sv",
        "da", "nb", "fi", "zh", "ko", "hi", "id", "vi", "th", "az",
    ]

    /// Eski ya da yakın dil kodları.
    private static let aliases = ["iw": "he", "in": "id", "no": "nb", "nn": "nb", "mo": "ro"]

    /// `pt-BR` → `pt`, `zh-Hans-CN` → `zh`, `iw` → `he`; dil desteklenmiyorsa `nil`.
    static func match(_ tag: String?) -> String? {
        guard let tag else { return nil }
        let code = DeviceContext.normalizedLanguageTag(tag).split(separator: "-").first.map { $0.lowercased() } ?? ""
        let language = aliases[code] ?? code
        return supported.contains(language) ? language : nil
    }
}
