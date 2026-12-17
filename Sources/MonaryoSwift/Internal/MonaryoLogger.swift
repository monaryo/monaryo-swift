import Foundation
import os

extension Monaryo {
    /// SDK günlük düzeyi. Her düzey kendinden önemli olanları da kapsar (`info`, `warn` ve `error` iletilerini de yazar).
    public enum LogLevel: Int, Sendable, Comparable, CaseIterable {
        /// Hiçbir şey yazılmaz.
        case none = 0
        /// Yalnız başarısız işlemler (ör. bildirilemeyen işlem, reddedilen olaylar).
        case error = 1
        /// Hatalar ve dikkat gerektiren durumlar (ör. doğrulanamayan yanıt imzası). Varsayılan.
        case warn = 2
        /// Olağan akıştaki önemli adımlar (ör. önbelleğe geri dönüş, kuyrukta bekleyen olaylar).
        case info = 3
        /// Geliştirme sırasında işe yarayan ayrıntılar (ör. yeniden denemeler, satın alma adımları).
        case debug = 4

        public static func < (lhs: LogLevel, rhs: LogLevel) -> Bool {
            lhs.rawValue < rhs.rawValue
        }
    }

    /// SDK'nın sistem günlüğüne (`os.Logger`, alt sistem `com.monaryo.sdk`) yazacağı en ayrıntılı düzey. Varsayılan `.warn`.
    ///
    /// `configure` çağrısından önce ya da sonra değiştirilebilir. Günlük iletileri API anahtarı, jeton, JWS, kullanıcı
    /// kimliği ya da e-posta gibi gizli ve kişisel veri içermez; hata yerine yalnız kodu yazılır.
    public static var logLevel: LogLevel {
        get { LogSettings.shared.level }
        set { LogSettings.shared.level = newValue }
    }
}

/// Günlük düzeyini iş parçacığı güvenli biçimde tutar.
final class LogSettings: @unchecked Sendable {
    typealias Sink = @Sendable (_ level: Monaryo.LogLevel, _ category: String, _ message: String) -> Void

    static let shared = LogSettings()

    private let lock = NSLock()
    private var currentLevel: Monaryo.LogLevel = .warn
    private var currentSink: Sink?

    var level: Monaryo.LogLevel {
        get { lock.withLock { currentLevel } }
        set { lock.withLock { currentLevel = newValue } }
    }

    /// Yazılan iletilerin kopyasını alır; birim testleri içindir.
    var sink: Sink? {
        get { lock.withLock { currentSink } }
        set { lock.withLock { currentSink = newValue } }
    }
}

/// `Monaryo.logLevel` ile süzülen günlük yazıcısı.
///
/// İletiler düz metin olarak ve herkese açık yazılır; bu yüzden çağıran taraf iletiye kişisel ya da gizli veri koymaz.
/// Hatalar `describe(_:)` ile yalnız kodlarına indirgenir.
struct MonaryoLogger: Sendable {
    let category: String
    private let logger: Logger

    init(category: String) {
        self.category = category
        self.logger = Logger(subsystem: "com.monaryo.sdk", category: category)
    }

    func error(_ message: @autoclosure () -> String) { log(.error, message) }
    func warn(_ message: @autoclosure () -> String) { log(.warn, message) }
    func info(_ message: @autoclosure () -> String) { log(.info, message) }
    func debug(_ message: @autoclosure () -> String) { log(.debug, message) }

    private func log(_ level: Monaryo.LogLevel, _ message: () -> String) {
        let settings = LogSettings.shared
        guard level != .none, level <= settings.level else { return }
        let text = message()
        settings.sink?(level, category, text)
        logger.log(level: Self.osLogType(level), "\(text, privacy: .public)")
    }

    private static func osLogType(_ level: Monaryo.LogLevel) -> OSLogType {
        switch level {
        case .none, .warn: return .default
        case .error: return .error
        case .info: return .info
        case .debug: return .debug
        }
    }

    /// Hatanın günlüğe yazılabilir özeti: yalnız kod, HTTP durumu, izleme kimliği ve mağaza kodu.
    ///
    /// Hata açıklamaları kullanıcı kimliği ya da sunucu ayrıntısı taşıyabildiği için günlüğe yazılmaz.
    static func describe(_ error: any Error) -> String {
        if error is CancellationError {
            return "cancelled"
        }
        guard let error = error as? MonaryoError else {
            let bridged = error as NSError
            return "\(bridged.domain)(\(bridged.code))"
        }
        var parts: [String] = []
        if let status = error.status { parts.append("status \(status)") }
        if let traceId = error.traceId { parts.append("trace_id \(traceId)") }
        if let reason = error.failureReason { parts.append("reason \(reason)") }
        if let storeCode = error.storeCode { parts.append("storeCode \(storeCode)") }
        return parts.isEmpty ? error.code : "\(error.code) [\(parts.joined(separator: ", "))]"
    }

    /// Yoldaki kullanıcı kimliğini gizler: `/sdk/v1/subscribers/{id}/wallet`.
    static func redactedPath(_ path: String) -> String {
        var segments = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        if let index = segments.firstIndex(of: "subscribers"), segments.indices.contains(index + 1) {
            segments[index + 1] = "{id}"
        }
        return segments.joined(separator: "/")
    }
}
