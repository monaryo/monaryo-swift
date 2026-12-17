import Foundation

/// Yapılandırma ve kimlik doğrulamaları.
enum Validation {
    static let publicKeyPrefix = "mpk_"
    static let secretKeyPrefix = "msk_"

    private static let allowedAppUserIDCharacters: Set<Character> = Set(
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._:@-"
    )

    /// Yalnız `mpk_` ile başlayan herkese açık anahtarlar kabul edilir; `msk_` reddedilir.
    static func validateAPIKey(_ apiKey: String) throws {
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw MonaryoError.invalidConfiguration(reason: "API anahtarı boş olamaz.")
        }
        guard trimmed == apiKey else {
            throw MonaryoError.invalidConfiguration(reason: "API anahtarı baştaki/sondaki boşluk içeremez.")
        }
        if apiKey.hasPrefix(secretKeyPrefix) {
            throw MonaryoError.invalidConfiguration(
                reason: "Gizli anahtar (msk_) uygulamaya gömülemez. Herkese açık (mpk_) anahtarı kullanın."
            )
        }
        guard apiKey.hasPrefix(publicKeyPrefix), apiKey.count > publicKeyPrefix.count else {
            throw MonaryoError.invalidConfiguration(reason: "API anahtarı mpk_ ile başlamalıdır.")
        }
    }

    static func validateBaseURL(_ url: URL) throws {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http", url.host != nil else {
            throw MonaryoError.invalidConfiguration(reason: "Temel adres http ya da https olmalıdır: \(url.absoluteString)")
        }
    }

    /// Yerleşim anahtarı konsolda tanımlanır; yalnız boş değer istemcide reddedilir, gerisini sunucu doğrular.
    static func validatePlacement(_ placement: String?) throws {
        guard let placement, placement.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        throw MonaryoError.client(.init(
            code: .validationFailed,
            message: "Yerleşim anahtarı boş olamaz.",
            fields: ["placement": "required"]
        ))
    }

    /// Akış kimliği: `^[a-z][a-z0-9-]{1,62}$` (sözleşme 3.13.1).
    static func validateFlowID(_ flowID: String) throws {
        let scalars = Array(flowID.unicodeScalars)
        let isValid = (2...63).contains(scalars.count) && ("a"..."z").contains(scalars[0]) && scalars.allSatisfy {
            ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "-"
        }
        guard !isValid else { return }
        throw MonaryoError.client(.init(
            code: .validationFailed,
            message: "Geçersiz akış kimliği: \(flowID)",
            fields: ["flowId": "invalid"]
        ))
    }

    /// Geliştirici kimliği: 1–128 karakter, `[A-Za-z0-9._:@-]`. SDK'nın ürettiği `$anon:<uuid>` kimlikleri de geçerlidir.
    static func isValidAppUserID(_ value: String) -> Bool {
        if IdentityStore.isAnonymous(value) {
            let uuidPart = value.dropFirst(IdentityStore.anonymousPrefix.count)
            return UUID(uuidString: String(uuidPart)) != nil
        }
        guard (1...128).contains(value.count) else { return false }
        return value.allSatisfy { allowedAppUserIDCharacters.contains($0) }
    }

    static func validateAppUserID(_ value: String) throws {
        guard isValidAppUserID(value) else {
            throw MonaryoError.invalidAppUserID(value)
        }
    }

    // MARK: - Web satın alması (sözleşme bölüm 3.16)

    /// Elle yazılan kodu olduğu gibi, uygulamayı açan adresten `monaryo_code` değerini alır. Biçimi sunucu doğrular.
    static func webRedemptionCode(in value: String) throws -> String {
        var code = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if let name = code.range(of: "[?&#]monaryo_code=", options: .regularExpression) {
            code = String(code[name.upperBound...].prefix { $0 != "&" && $0 != "#" })
        } else if code.contains("://") {
            code = ""
        }
        guard !code.isEmpty else {
            throw MonaryoError.client(.init(
                code: .validationFailed,
                message: "Kullanma kodu bulunamadı.",
                fields: ["code": "required"]
            ))
        }
        return code
    }

    // MARK: - Öznitelikler (sözleşme bölüm 3.5)

    static let maxAttributeValueLength = 500
    static let maxAttributesPerRequest = 50

    /// `^[A-Za-z][A-Za-z0-9_.-]{0,39}$`
    static func isValidCustomAttributeKey(_ key: String) -> Bool {
        let scalars = Array(key.unicodeScalars)
        guard (1...40).contains(scalars.count), isASCIILetter(scalars[0]) else { return false }
        return scalars.dropFirst().allSatisfy { scalar in
            isASCIILetter(scalar) || ("0"..."9").contains(scalar) || scalar == "_" || scalar == "." || scalar == "-"
        }
    }

    private static func isASCIILetter(_ scalar: Unicode.Scalar) -> Bool {
        ("A"..."Z").contains(scalar) || ("a"..."z").contains(scalar)
    }

    /// Öznitelikleri istemci tarafında doğrular. Rezerve olmayan `$` anahtarları (`$ip` dahil) ve
    /// desen dışı özel anahtarlar reddedilir; değer en çok 500 karakter, tek çağrıda en çok 50 anahtar.
    static func validateAttributes(_ attributes: [String: String?]) throws {
        guard !attributes.isEmpty else {
            throw MonaryoError.invalidAttributes(fields: ["attributes": "required"])
        }
        guard attributes.count <= maxAttributesPerRequest else {
            throw MonaryoError.invalidAttributes(fields: ["attributes": "too_many"])
        }
        var fields: [String: String] = [:]
        for (key, value) in attributes {
            if key.hasPrefix("$") {
                if !SubscriberAttributeKey.reserved.contains(key) { fields[key] = "unknown_reserved_key" }
            } else if !isValidCustomAttributeKey(key) {
                fields[key] = "invalid_key"
            }
            // Karakter sayısı Unicode kod noktası olarak sayılır (diğer SDK'larla aynı).
            if fields[key] == nil, let value, value.unicodeScalars.count > maxAttributeValueLength {
                fields[key] = "too_long"
            }
        }
        if !fields.isEmpty {
            throw MonaryoError.invalidAttributes(fields: fields)
        }
    }

    // MARK: - Cüzdan (sözleşme bölüm 3.10)

    static let maxWalletAmount: Int64 = 1_000_000_000
    static let maxWalletPageSize = 200
    static let maxIdempotencyKeyLength = 200

    static func validateSpend(currency: String, amount: Int64, idempotencyKey: String) throws {
        var fields: [String: String] = [:]
        if isBlank(currency) { fields["currency"] = "invalid" }
        if !(1...maxWalletAmount).contains(amount) { fields["amount"] = "invalid" }
        if !isValidIdempotencyKey(idempotencyKey) { fields["Idempotency-Key"] = "invalid" }
        try throwInvalidWalletRequest(fields)
    }

    static func validateWalletPage(currency: String?, limit: Int?, cursor: String?) throws {
        var fields: [String: String] = [:]
        if let currency, isBlank(currency) { fields["currency"] = "invalid" }
        if let limit, !(1...maxWalletPageSize).contains(limit) { fields["limit"] = "invalid" }
        if let cursor, cursor.isEmpty { fields["cursor"] = "invalid" }
        try throwInvalidWalletRequest(fields)
    }

    /// Başlık değeri olarak taşınabilen anahtar: 1–200 yazdırılabilir ASCII, uçlarda boşluk yok.
    private static func isValidIdempotencyKey(_ key: String) -> Bool {
        let bytes = Array(key.utf8)
        guard (1...maxIdempotencyKeyLength).contains(bytes.count), bytes.first != 0x20, bytes.last != 0x20 else { return false }
        return bytes.allSatisfy { (0x20...0x7E).contains($0) }
    }

    private static func isBlank(_ value: String) -> Bool {
        value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func throwInvalidWalletRequest(_ fields: [String: String]) throws {
        guard !fields.isEmpty else { return }
        throw MonaryoError.client(.init(
            code: .validationFailed,
            message: "Geçersiz cüzdan isteği: \(fields.keys.sorted().joined(separator: ", "))",
            fields: fields
        ))
    }
}
