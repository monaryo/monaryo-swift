import CryptoKit
import Foundation
import Security

/// İmzalı yanıt (trusted entitlements) doğrulama kipi (sözleşme 3.7.3).
public enum EntitlementVerificationMode: String, Sendable, CaseIterable {
    /// Doğrulama yapılmaz; `CustomerInfo.verification` her zaman `notRequested` olur.
    case disabled
    /// Varsayılan. Yanıtlar doğrulanır, sonuç `CustomerInfo.verification` alanına yazılır; doğrulanamayan
    /// yanıttaki haklar yine döner.
    case informational
    /// Doğrulanamayan yanıt `signature_verification_failed` istemci hatasıyla reddedilir ve önbellek güncellenmez.
    case enforced
}

extension CustomerInfo {
    /// Yanıt imzası doğrulamasının sonucu (sözleşme 3.7). StoreKit'in genel `VerificationResult` türüyle
    /// çakışmaması için `CustomerInfo.VerificationResult` olarak iç içe tanımlıdır.
    public enum VerificationResult: String, Sendable, Codable, Hashable, CaseIterable {
        /// Doğrulama istenmedi (`disabled`) ya da kayıt 1.1.0 öncesi önbellekten geldi.
        case notRequested
        /// İmza geçerli; yanıt Monaryo'dan değiştirilmeden geldi.
        case verified
        /// İmza yok, geçersiz, eski ya da anahtar bulunamadı.
        case failed

        public init(from decoder: Decoder) throws {
            let raw = try decoder.singleValueContainer().decode(String.self)
            self = VerificationResult(rawValue: raw) ?? .notRequested
        }
    }
}

/// İmza iletisinin kurulması ve Ed25519 doğrulaması (sözleşme 3.7.2). Saf yardımcılar; durum tutmaz.
enum ResponseSignature {
    static let version = "monaryo-sdk-signature-v1"
    /// İzin verilen en büyük saat kayması (5 dakika).
    static let maxClockSkew: TimeInterval = 5 * 60
    /// Nonce için üretilen rastgele bayt sayısı (sözleşme: en az 16).
    static let nonceByteCount = 16

    static let nonceHeader = "X-Monaryo-Nonce"
    static let signatureHeader = "X-Monaryo-Signature"
    static let keyIDHeader = "X-Monaryo-Signature-Key-Id"
    static let timestampHeader = "X-Monaryo-Signature-Timestamp"

    /// Açık anahtar kimliği: SHA-256 özetinin ilk 8 baytı, küçük harf onaltılık.
    static func keyID(for publicKey: Data) -> String {
        hex(Data(SHA256.hash(data: publicKey)).prefix(8))
    }

    static func sha256Hex(_ data: Data) -> String {
        hex(Data(SHA256.hash(data: data)))
    }

    /// İmzalanan yedi satırlık ileti; satırlar `\n` ile ayrılır, sonda satır sonu yoktur.
    static func message(
        keyID: String,
        nonce: String?,
        method: String,
        pathAndQuery: String,
        status: Int,
        timestamp: String,
        body: Data
    ) -> Data {
        let lines = [
            version,
            keyID,
            nonce ?? "",
            "\(method.uppercased()) \(pathAndQuery)",
            String(status),
            timestamp,
            sha256Hex(body),
        ]
        return Data(lines.joined(separator: "\n").utf8)
    }

    /// SDK'nın gönderdiği biçimiyle yüzde kodlu yol ve (varsa) ham sorgu. Temel adresin yol öneki dahildir;
    /// şema, sunucu ve `#` parçası girmez.
    static func pathAndQuery(of url: URL) -> String {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url.path
        }
        var result = components.percentEncodedPath
        if result.isEmpty { result = "/" }
        if let query = components.percentEncodedQuery, !query.isEmpty {
            result += "?" + query
        }
        return result
    }

    /// Kriptografik olarak rastgele 16 bayt, standart base64 (24 karakter).
    static func makeNonce() -> String {
        var bytes = [UInt8](repeating: 0, count: nonceByteCount)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        if status != errSecSuccess {
            // Sistem rastgele kaynağı kullanılamazsa Swift'in kriptografik üreteci (SystemRandomNumberGenerator) kullanılır.
            var generator = SystemRandomNumberGenerator()
            bytes = (0..<nonceByteCount).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
        }
        return Data(bytes).base64EncodedString()
    }

    /// Ed25519 imzasını CryptoKit ile doğrular.
    static func isValid(signature: Data, message: Data, publicKey: Data) -> Bool {
        guard signature.count == 64,
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKey)
        else {
            return false
        }
        return key.isValidSignature(signature, for: message)
    }

    /// Standart base64 metnini 32 baytlık Ed25519 açık anahtarına çevirir; geçersizse `nil`.
    static func decodePublicKey(_ base64: String) -> Data? {
        guard let data = Data(base64Encoded: base64.trimmingCharacters(in: .whitespacesAndNewlines)),
              data.count == 32,
              (try? Curve25519.Signing.PublicKey(rawRepresentation: data)) != nil
        else {
            return nil
        }
        return data
    }

    private static func hex<D: Sequence>(_ bytes: D) -> String where D.Element == UInt8 {
        bytes.map { String(format: "%02x", $0) }.joined()
    }
}

/// `GET /sdk/v1/keys` yanıtı (sözleşme 3.7.1).
struct SigningKeysResponse: Decodable, Sendable {
    struct Key: Decodable, Sendable {
        let keyId: String
        let algorithm: String
        let publicKey: String
    }

    let signatureVersion: String?
    let keys: [Key]
}

/// Yanıttaki anahtar kimliğine karşılık gelen açık anahtarı bulur.
///
/// - Uygulamaya gömülü anahtarlar (`signingPublicKeys`) verilmişse yalnız onlar kullanılır.
/// - Verilmemişse cihazdaki kalıcı anahtar önbelleği (ilk kullanımda güven, TOFU) kullanılır; bilinmeyen anahtar
///   kimliğinde `GET /sdk/v1/keys` yeniden okunur. Aynı kimlik için en çok dakikada bir okunur; döngü yoktur.
actor SigningKeyResolver {
    typealias Fetcher = @Sendable () async throws -> SigningKeysResponse

    static let storageKey = "com.monaryo.sdk.signingKeys"
    /// Aynı anahtar kimliği için iki `/keys` okuması arasındaki en kısa süre.
    static let refetchInterval: TimeInterval = 60

    private let embeddedKeys: [String: Data]?
    private let store: any KeyValueStore
    private let fetcher: Fetcher
    private let now: @Sendable () -> Date
    private let logger = MonaryoLogger(category: "Signature")
    private var lastFetchByKeyID: [String: Date] = [:]
    private var inFlightFetch: Task<[String: Data], Error>?

    init(embeddedKeys: [String: Data]?, store: any KeyValueStore, now: @escaping @Sendable () -> Date, fetcher: @escaping Fetcher) {
        self.embeddedKeys = embeddedKeys
        self.store = store
        self.now = now
        self.fetcher = fetcher
    }

    /// Gömülü anahtar metinlerini doğrular ve kimlikleriyle eşler.
    ///
    /// - Throws: Bir anahtar 32 baytlık standart base64 Ed25519 açık anahtarı değilse `invalidConfiguration`.
    static func embeddedKeyMap(_ keys: [String]?) throws -> [String: Data]? {
        guard let keys, !keys.isEmpty else { return nil }
        var map: [String: Data] = [:]
        for key in keys {
            guard let data = ResponseSignature.decodePublicKey(key) else {
                throw MonaryoError.invalidConfiguration(
                    reason: "signingPublicKeys yalnız 32 baytlık, standart base64 Ed25519 açık anahtarları içermelidir."
                )
            }
            map[ResponseSignature.keyID(for: data)] = data
        }
        return map
    }

    func publicKey(for keyID: String) async -> Data? {
        if let embeddedKeys {
            return embeddedKeys[keyID]
        }
        if let cached = loadCache()[keyID] {
            return cached
        }
        let current = now()
        if let last = lastFetchByKeyID[keyID], current.timeIntervalSince(last) < Self.refetchInterval, current >= last {
            return nil
        }
        lastFetchByKeyID[keyID] = current
        do {
            let keys = try await fetchKeys()
            return keys[keyID]
        } catch {
            logger.warn("İmza anahtarları alınamadı: \(MonaryoLogger.describe(error))")
            return nil
        }
    }

    /// Eşzamanlı istekler tek bir `/keys` okumasını paylaşır.
    private func fetchKeys() async throws -> [String: Data] {
        if let inFlightFetch {
            return try await inFlightFetch.value
        }
        let fetcher = self.fetcher
        let task = Task<[String: Data], Error> {
            let response = try await fetcher()
            return Self.validKeys(from: response)
        }
        inFlightFetch = task
        defer { inFlightFetch = nil }
        let keys = try await task.value
        if !keys.isEmpty {
            saveCache(keys)
        }
        return keys
    }

    /// Yalnız `Ed25519`, 32 bayt ve kimliği yeniden hesaplanan değerle eşleşen anahtarlar kabul edilir.
    static func validKeys(from response: SigningKeysResponse) -> [String: Data] {
        var result: [String: Data] = [:]
        for key in response.keys where key.algorithm == "Ed25519" {
            guard let data = ResponseSignature.decodePublicKey(key.publicKey),
                  ResponseSignature.keyID(for: data) == key.keyId
            else {
                continue
            }
            result[key.keyId] = data
        }
        return result
    }

    private func loadCache() -> [String: Data] {
        guard let data = store.data(forKey: Self.storageKey),
              let raw = try? JSONDecoder().decode([String: String].self, from: data)
        else {
            return [:]
        }
        var result: [String: Data] = [:]
        for (keyID, base64) in raw {
            if let key = ResponseSignature.decodePublicKey(base64), ResponseSignature.keyID(for: key) == keyID {
                result[keyID] = key
            }
        }
        return result
    }

    private func saveCache(_ keys: [String: Data]) {
        let raw = keys.mapValues { $0.base64EncodedString() }
        guard let data = try? JSONEncoder().encode(raw) else { return }
        store.set(data, forKey: Self.storageKey)
    }
}

/// Bir HTTP yanıtının imzasını doğrular (sözleşme 3.7.3).
struct ResponseVerifier: Sendable {
    let mode: EntitlementVerificationMode
    let keys: SigningKeyResolver
    let now: @Sendable () -> Date

    /// - Parameters:
    ///   - request: Gönderilen istek (yöntem ve yol+sorgu iletiye girer).
    ///   - nonce: Bu istek için üretilip gönderilen nonce.
    ///   - response: Sunucu yanıtı.
    func verify(request: HTTPRequest, nonce: String?, response: HTTPResponse) async -> CustomerInfo.VerificationResult {
        guard mode != .disabled else { return .notRequested }
        guard let signatureText = response.header(ResponseSignature.signatureHeader),
              let keyID = response.header(ResponseSignature.keyIDHeader),
              let timestamp = response.header(ResponseSignature.timestampHeader),
              let signature = Data(base64Encoded: signatureText.trimmingCharacters(in: .whitespaces)),
              let milliseconds = Int64(timestamp)
        else {
            return .failed
        }
        let signedAt = Date(timeIntervalSince1970: TimeInterval(milliseconds) / 1000)
        guard abs(now().timeIntervalSince(signedAt)) <= ResponseSignature.maxClockSkew else {
            return .failed
        }
        guard let publicKey = await keys.publicKey(for: keyID) else {
            return .failed
        }
        let message = ResponseSignature.message(
            keyID: keyID,
            nonce: nonce,
            method: request.method,
            pathAndQuery: ResponseSignature.pathAndQuery(of: request.url),
            status: response.statusCode,
            timestamp: timestamp,
            body: response.body
        )
        return ResponseSignature.isValid(signature: signature, message: message, publicKey: publicKey) ? .verified : .failed
    }
}
