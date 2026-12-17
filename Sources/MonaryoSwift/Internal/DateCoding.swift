import Foundation

/// API yanıtları için JSON kodlayıcı/çözücü üretimi.
enum MonaryoCoding {
    private static let fractionalStyle = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    private static let plainStyle = Date.ISO8601FormatStyle()

    /// ISO 8601 UTC tarihini (kesirli saniyeli ya da saniyesiz) çözer.
    static func parseDate(_ string: String) -> Date? {
        if let date = try? plainStyle.parse(string) { return date }
        if let date = try? fractionalStyle.parse(string) { return date }
        return nil
    }

    /// Tarihi saniye hassasiyetinde ISO 8601 UTC metnine çevirir (ör. `2026-12-12T09:30:00Z`).
    static func formatDate(_ date: Date) -> String {
        plainStyle.format(date)
    }

    /// Sunucu yanıtlarını çözen `JSONDecoder`.
    static func makeAPIDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let string = try container.decode(String.self)
            guard let date = parseDate(string) else {
                throw DecodingError.dataCorruptedError(
                    in: container,
                    debugDescription: "ISO 8601 tarih bekleniyordu: \(string)"
                )
            }
            return date
        }
        return decoder
    }

    /// İstek gövdelerini kodlayan `JSONEncoder`.
    static func makeAPIEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }
}
