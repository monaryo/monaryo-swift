import Foundation

/// Monaryo `/sdk/v1` uçlarını çağıran istemci: başlıklar, yeniden deneme ve hata çözme burada yapılır.
struct APIClient: Sendable {
    typealias Sleeper = @Sendable (_ nanoseconds: UInt64) async throws -> Void

    static let sdkVersion = "1.4.0"
    static let sdkHeader = "swift/\(sdkVersion)"
    static let platform: String = {
        #if os(macOS)
        return "macos"
        #else
        return "ios"
        #endif
    }()

    /// Yeniden denenebilir HTTP durumları (sözleşme bölüm 1).
    static let retryableStatuses: Set<Int> = [429, 502, 503, 504]
    /// İlk deneme dahil en çok deneme sayısı.
    static let maxAttempts = 3
    static let baseDelay: TimeInterval = 0.5
    static let maxDelay: TimeInterval = 8
    static let requestTimeout: TimeInterval = 15

    /// Ağ hatasında (yanıt alınamadan) isteğin yinelenip yinelenmeyeceği. Yalnız `Idempotency-Key` taşıyan isteklerde
    /// kullanılır: yanıtı kaybolan isteğin sunucuda işlenmiş olması yinelemeyi zararsız kılar.
    enum NetworkRetryPolicy: Sendable {
        /// Yinelenmez.
        case never
        /// İptal dışındaki her ağ hatasında yinelenir.
        case always
        /// Yalnız kısa sürede düzelebilen bağlantı hatalarında yinelenir.
        case transientOnly

        func allowsRetry(after error: URLError) -> Bool {
            switch self {
            case .never: return false
            case .always: return true
            case .transientOnly: return APIClient.transientNetworkErrors.contains(error.code)
            }
        }
    }

    /// Kısa sürede düzelebilen bağlantı hataları; sertifika, adres ve yetki hataları yinelenmez.
    static let transientNetworkErrors: Set<URLError.Code> = [
        .timedOut, .networkConnectionLost, .notConnectedToInternet, .cannotConnectToHost, .cannotFindHost,
        .dnsLookupFailed, .secureConnectionFailed,
    ]

    /// İmzalı yanıtlarda bu yol imzalanmaz ve nonce gönderilmez (sözleşme 3.7.1).
    static let signingKeysPath = "/sdk/v1/keys"

    let apiKey: String
    let baseURL: URL
    let transport: any HTTPTransport
    let sleep: Sleeper
    /// Yanıt imzası doğrulayıcısı; kip `disabled` ise `nil`.
    let verifier: ResponseVerifier?
    private let logger = MonaryoLogger(category: "Signature")
    private let networkLogger = MonaryoLogger(category: "Network")

    init(
        apiKey: String,
        baseURL: URL,
        transport: any HTTPTransport,
        sleep: @escaping Sleeper = { try await Task.sleep(nanoseconds: $0) },
        verifier: ResponseVerifier? = nil
    ) {
        self.apiKey = apiKey
        self.baseURL = baseURL
        self.transport = transport
        self.sleep = sleep
        self.verifier = verifier.flatMap { $0.mode == .disabled ? nil : $0 }
    }

    /// Doğrulama kipi.
    var verificationMode: EntitlementVerificationMode {
        verifier?.mode ?? .disabled
    }

    // MARK: - Uçlar

    func getSubscriber(appUserID: String) async throws -> CustomerInfo {
        let (response, verification): (SubscriberResponse, CustomerInfo.VerificationResult) = try await performVerified(
            method: "GET",
            path: "/sdk/v1/subscribers/\(Self.encodePathSegment(appUserID))"
        )
        var info = response.subscriber
        info.verification = verification
        return info
    }

    /// Ağ geçici olarak kesilirse sınırlı sayıda yinelenir: işlem mağazada ödenmiştir ve `Idempotency-Key` (işlem
    /// kimliği) aynı işlemin iki kez yazılmasını önler.
    func postApplePurchase(_ body: ApplePurchaseRequest, idempotencyKey: String) async throws -> SubscriberResponse {
        var (response, verification): (SubscriberResponse, CustomerInfo.VerificationResult) = try await performVerified(
            method: "POST",
            path: "/sdk/v1/purchases",
            body: try encode(body),
            idempotencyKey: idempotencyKey,
            networkRetry: .transientOnly
        )
        response.subscriber.verification = verification
        return response
    }

    func identify(appUserID: String, newAppUserID: String) async throws -> IdentifyResponse {
        var (response, verification): (IdentifyResponse, CustomerInfo.VerificationResult) = try await performVerified(
            method: "POST",
            path: "/sdk/v1/subscribers/\(Self.encodePathSegment(appUserID))/identify",
            body: try encode(IdentifyRequest(newAppUserId: newAppUserID))
        )
        response.subscriber.verification = verification
        return response
    }

    /// `GET /sdk/v1/offers` (sözleşme 3.8.1).
    func offers(appUserID: String, productID: String?) async throws -> [StoreOffer] {
        var query = "appUserId=\(Self.encodePathSegment(appUserID))"
        if let productID, !productID.isEmpty {
            query += "&productId=\(Self.encodePathSegment(productID))"
        }
        let response: OffersResponse = try await perform(method: "GET", path: "/sdk/v1/offers", query: query)
        return response.offers
    }

    /// `POST /sdk/v1/offers/sign` (sözleşme 3.8.2). İmza önbelleğe alınmaz.
    func signOffer(_ body: SignOfferRequest) async throws -> PromotionalOfferSignature {
        try await perform(method: "POST", path: "/sdk/v1/offers/sign", body: try encode(body))
    }

    /// `POST /sdk/v1/test-store/purchases` (sözleşme 3.9.1).
    func postTestStorePurchase(_ body: TestStorePurchaseRequest, idempotencyKey: String) async throws -> TestStorePurchaseResponse {
        var (response, verification): (TestStorePurchaseResponse, CustomerInfo.VerificationResult) = try await performVerified(
            method: "POST",
            path: "/sdk/v1/test-store/purchases",
            body: try encode(body),
            idempotencyKey: idempotencyKey
        )
        response.subscriber.verification = verification
        return response
    }

    /// `GET /sdk/v1/keys`: imzasız ve kimlik doğrulamasız uç (sözleşme 3.7.1).
    static func fetchSigningKeys(
        apiKey: String,
        baseURL: URL,
        transport: any HTTPTransport,
        sleep: @escaping Sleeper
    ) async throws -> SigningKeysResponse {
        let client = APIClient(apiKey: apiKey, baseURL: baseURL, transport: transport, sleep: sleep)
        return try await client.perform(method: "GET", path: signingKeysPath)
    }

    func setAttributes(appUserID: String, attributes: [String: String?]) async throws -> SetAttributesResult {
        try await perform(
            method: "POST",
            path: "/sdk/v1/subscribers/\(Self.encodePathSegment(appUserID))/attributes",
            body: try encode(AttributesRequest(attributes: attributes))
        )
    }

    /// `country` (ISO 3166-1 alpha-2) ve `appVersion` yalnız doluysa gönderilir (sözleşme 3.4.1).
    func offerings(
        appUserID: String,
        country: String? = nil,
        appVersion: String? = nil,
        placement: String? = nil
    ) async throws -> (OfferingsResponse, CustomerInfo.VerificationResult) {
        var query = "appUserId=\(Self.encodePathSegment(appUserID))"
        if let country, !country.isEmpty {
            query += "&country=\(Self.encodePathSegment(country))"
        }
        if let appVersion, !appVersion.isEmpty {
            query += "&appVersion=\(Self.encodePathSegment(appVersion))"
        }
        if let placement {
            query += "&placement=\(Self.encodePathSegment(placement))"
        }
        return try await performVerified(method: "GET", path: "/sdk/v1/offerings", query: query)
    }

    /// Apple Ads jetonunu gönderir (sözleşme 3.15).
    func postAppleAdsAttribution(appUserID: String, token: String) async throws -> AppleAdsAttributionStatus {
        let response: AppleAdsAttributionResponse = try await perform(
            method: "POST",
            path: "/sdk/v1/subscribers/\(Self.encodePathSegment(appUserID))/apple-ads-attribution",
            body: try encode(AppleAdsAttributionRequest(token: token))
        )
        return response.status
    }

    /// Web satın almasını bu kullanıcıya bağlar (sözleşme 3.16). Aynı kullanıcı için tekrarı başarılı olduğundan ağ hatasında
    /// yinelemek güvenlidir.
    func redeemWebPurchase(appUserID: String, code: String) async throws -> CustomerInfo {
        var (response, verification): (SubscriberResponse, CustomerInfo.VerificationResult) = try await performVerified(
            method: "POST",
            path: "/sdk/v1/web-redemptions",
            body: try encode(WebRedemptionRequest(appUserId: appUserID, code: code)),
            networkRetry: .always
        )
        response.subscriber.verification = verification
        return response.subscriber
    }

    /// `GET /sdk/v1/flows/{flowId}` (sözleşme 3.13.1). Önbelleğe alınmaz.
    func flow(id: String) async throws -> MonaryoFlow {
        let response: FlowResponse = try await perform(method: "GET", path: "/sdk/v1/flows/\(Self.encodePathSegment(id))")
        return response.flow
    }

    /// `GET /sdk/v1/customer-center` (sözleşme 3.14.1). Önbelleğe alınmaz: teklif uygunluğu her istekte yeniden hesaplanır.
    func customerCenter(appUserID: String, target: CustomerCenterTarget, locale: String?, sessionID: String) async throws -> CustomerCenterConfig {
        var query = "appUserId=\(Self.encodePathSegment(appUserID))&store=\(Self.encodePathSegment(target.store))"
        query += "&productId=\(Self.encodePathSegment(target.productID))&sessionId=\(sessionID)"
        if let locale, !locale.isEmpty { query += "&locale=\(Self.encodePathSegment(locale))" }
        return try await perform(method: "GET", path: "/sdk/v1/customer-center", query: query)
    }

    /// İade yerine sunulan süreli erişimi ister (sözleşme 3.14.2). Aynı oturumun tekrarı yeni hak vermez.
    func claimCustomerCenterAccess(_ body: CustomerCenterAccessRequest) async throws {
        let _: IgnoredResponse = try await perform(
            method: "POST",
            path: "/sdk/v1/customer-center/promotional-access",
            body: try encode(body)
        )
    }

    /// Paywall ve akış olaylarını gönderir (sözleşme 3.6, 3.13.2). Olay kimlikleri idempotent olduğundan yeniden deneme güvenlidir.
    func postEvents(_ events: [PaywallEventPayload]) async throws -> EventsResponse {
        try await perform(
            method: "POST",
            path: "/sdk/v1/events",
            body: try encode(EventsRequest(events: events))
        )
    }

    // MARK: - Cüzdan (sözleşme 3.10)

    func wallet(appUserID: String) async throws -> Wallet {
        var (wallet, verification): (Wallet, CustomerInfo.VerificationResult) = try await performVerified(
            method: "GET",
            path: Self.walletPath(appUserID)
        )
        wallet.verification = verification
        return wallet
    }

    func walletTransactions(appUserID: String, currency: String?, limit: Int?, cursor: String?) async throws -> WalletTransactionPage {
        let query = [("currency", currency), ("limit", limit.map(String.init)), ("cursor", cursor)]
            .compactMap { name, value in value.map { "\(name)=\(Self.encodePathSegment($0))" } }
            .joined(separator: "&")
        var (page, verification): (WalletTransactionPage, CustomerInfo.VerificationResult) = try await performVerified(
            method: "GET",
            path: Self.walletPath(appUserID) + "/transactions",
            query: query.isEmpty ? nil : query
        )
        page.verification = verification
        return page
    }

    /// Bütün denemelerde aynı `Idempotency-Key` gider; anahtar sayesinde ağ hatasından sonra yinelemek güvenlidir.
    func spendCurrency(appUserID: String, body: SpendCurrencyRequest, idempotencyKey: String) async throws -> WalletOperation {
        do {
            var (operation, verification): (WalletOperation, CustomerInfo.VerificationResult) = try await performVerified(
                method: "POST",
                path: Self.walletPath(appUserID) + "/spend",
                body: try encode(body),
                idempotencyKey: idempotencyKey,
                networkRetry: .always
            )
            operation.verification = verification
            return operation
        } catch let error as MonaryoError {
            throw error.withIdempotencyKey(idempotencyKey)
        }
    }

    private static func walletPath(_ appUserID: String) -> String {
        "/sdk/v1/subscribers/\(encodePathSegment(appUserID))/wallet"
    }

    // MARK: - Çekirdek

    private func encode<T: Encodable>(_ value: T) throws -> Data {
        do {
            return try MonaryoCoding.makeAPIEncoder().encode(value)
        } catch {
            throw MonaryoError.decoding(description: "İstek gövdesi kodlanamadı: \(error)")
        }
    }

    private func makeRequest(
        method: String,
        path: String,
        query: String?,
        body: Data?,
        idempotencyKey: String?,
        nonce: String?
    ) throws -> HTTPRequest {
        var base = baseURL.absoluteString
        while base.hasSuffix("/") { base.removeLast() }
        var string = base + path
        if let query { string += "?" + query }
        guard let url = URL(string: string) else {
            throw MonaryoError.invalidConfiguration(reason: "İstek adresi oluşturulamadı: \(string)")
        }
        var headers: [String: String] = [
            "Authorization": "Bearer \(apiKey)",
            "Accept": "application/json",
            "X-Monaryo-SDK": Self.sdkHeader,
            "X-Monaryo-Platform": Self.platform,
        ]
        if body != nil {
            headers["Content-Type"] = "application/json"
        }
        if let idempotencyKey {
            headers["Idempotency-Key"] = idempotencyKey
        }
        if let nonce {
            headers[ResponseSignature.nonceHeader] = nonce
        }
        return HTTPRequest(method: method, url: url, headers: headers, body: body, timeout: Self.requestTimeout)
    }

    private func perform<T: Decodable>(
        method: String,
        path: String,
        query: String? = nil,
        body: Data? = nil,
        idempotencyKey: String? = nil
    ) async throws -> T {
        let (value, _): (T, CustomerInfo.VerificationResult) = try await performVerified(
            method: method,
            path: path,
            query: query,
            body: body,
            idempotencyKey: idempotencyKey
        )
        return value
    }

    /// İsteği gönderir, yeniden denenebilir durumlarda üstel geri çekilmeyle tekrarlar ve son yanıtın imzasını
    /// doğrular (sözleşme 3.7.3). Her denemede yeni bir nonce üretilir.
    ///
    /// - `enforced` kipinde doğrulanamayan yanıt `signature_verification_failed` ile reddedilir. Yalnız 429 ve
    ///   5xx yanıtlarında (vekil sunucu imzasız 502/503 döndürebilir; gövdeden veri alınmaz) sunucu hatası korunur,
    ///   böylece güvenilir önbelleğe geri dönülebilir.
    private func performVerified<T: Decodable>(
        method: String,
        path: String,
        query: String? = nil,
        body: Data? = nil,
        idempotencyKey: String? = nil,
        networkRetry: NetworkRetryPolicy = .never
    ) async throws -> (T, CustomerInfo.VerificationResult) {
        let signsResponse = verifier != nil && path.hasPrefix("/sdk/v1/") && path != Self.signingKeysPath
        var attempt = 0
        while true {
            attempt += 1
            let nonce = signsResponse ? ResponseSignature.makeNonce() : nil
            let request = try makeRequest(
                method: method,
                path: path,
                query: query,
                body: body,
                idempotencyKey: idempotencyKey,
                nonce: nonce
            )
            let response: HTTPResponse
            do {
                response = try await transport.send(request)
            } catch let error as URLError {
                if error.code == .cancelled { throw CancellationError() }
                if networkRetry.allowsRetry(after: error), attempt < Self.maxAttempts {
                    networkLogger.debug("Ağ hatası (\(error.code.rawValue)); \(method) \(MonaryoLogger.redactedPath(path)) yeniden deneniyor (\(attempt)/\(Self.maxAttempts)).")
                    try await sleep(Self.backoffNanoseconds(attempt: attempt, retryAfter: nil))
                    continue
                }
                throw MonaryoError.network(error)
            }

            let isSuccess = (200..<300).contains(response.statusCode)
            if !isSuccess, Self.retryableStatuses.contains(response.statusCode), attempt < Self.maxAttempts {
                try await sleep(Self.backoffNanoseconds(attempt: attempt, retryAfter: response.header("Retry-After")))
                continue
            }

            var verification = CustomerInfo.VerificationResult.notRequested
            if signsResponse, let verifier {
                verification = await verifier.verify(request: request, nonce: nonce, response: response)
                if verification == .failed {
                    let transient = response.statusCode >= 500 || response.statusCode == 429
                    if verifier.mode == .enforced {
                        // Geçici hatada gövdeye güvenilmez; yalnız durum kodu taşınır.
                        if transient {
                            throw MonaryoError.server(Self.decodeError(HTTPResponse(statusCode: response.statusCode)))
                        }
                        throw MonaryoError.client(.init(
                            code: .signatureVerificationFailed,
                            message: "Monaryo yanıt imzası doğrulanamadı: \(method) \(MonaryoLogger.redactedPath(path)) (\(response.statusCode))."
                        ))
                    }
                    logger.warn("Yanıt imzası doğrulanamadı (\(method) \(MonaryoLogger.redactedPath(path)), \(response.statusCode)).")
                }
            }

            if isSuccess {
                do {
                    return (try MonaryoCoding.makeAPIDecoder().decode(T.self, from: response.body), verification)
                } catch {
                    throw MonaryoError.decoding(description: String(describing: error))
                }
            }
            throw MonaryoError.server(Self.decodeError(response))
        }
    }

    /// Üstel geri çekilme: 0,5 sn, 1 sn, … (en çok 8 sn) + %20'ye kadar rastgele sapma.
    /// `Retry-After` (saniye) daha uzunsa ona uyulur.
    static func backoffNanoseconds(attempt: Int, retryAfter: String?) -> UInt64 {
        let exponential = min(maxDelay, baseDelay * pow(2, Double(attempt - 1)))
        var delay = exponential + Double.random(in: 0...(exponential * 0.2))
        if let retryAfter, let seconds = TimeInterval(retryAfter.trimmingCharacters(in: .whitespaces)), seconds > delay {
            delay = min(seconds, maxDelay)
        }
        return UInt64(delay * 1_000_000_000)
    }

    /// Hata gövdesini `MonaryoError.ServerError` değerine çevirir.
    static func decodeError(_ response: HTTPResponse) -> MonaryoError.ServerError {
        let body = try? JSONDecoder().decode(ErrorBody.self, from: response.body)
        return MonaryoError.ServerError(
            status: body?.status ?? response.statusCode,
            code: body?.code ?? "unexpected_response",
            title: body?.title,
            detail: body?.detail,
            fields: body?.fields ?? [:],
            traceId: body?.traceId
        )
    }

    /// URL yol parçasını yüzde-kodlar. Yalnız RFC 3986 "unreserved" karakterler açık kalır.
    static func encodePathSegment(_ value: String) -> String {
        var allowed = CharacterSet()
        allowed.insert(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}
