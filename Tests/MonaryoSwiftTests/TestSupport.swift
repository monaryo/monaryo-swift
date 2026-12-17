import CryptoKit
import Foundation
@testable import MonaryoSwift

// MARK: - Sözleşmedeki örnek yanıtlar

enum Fixtures {
    /// Sözleşme 3.1 örnek yanıtı.
    static let subscriberJSON = #"""
    {
      "subscriber": {
        "appUserId": "user_42",
        "originalAppUserId": "$anon:3f1c…",
        "firstSeenAt": "2026-12-01T10:00:00Z",
        "requestedAt": "2026-12-12T09:30:00Z",
        "managementUrl": "https://apps.apple.com/account/subscriptions",
        "entitlements": {
          "premium": {
            "identifier": "premium",
            "isActive": true,
            "productId": "com.acme.premium.annual",
            "store": "apple",
            "periodType": "normal",
            "purchasedAt": "2026-12-01T10:05:00Z",
            "expiresAt": "2027-12-01T10:05:00Z",
            "willRenew": true,
            "isSandbox": false,
            "billingIssueDetectedAt": null,
            "unsubscribeDetectedAt": null
          }
        },
        "subscriptions": [
          {
            "productId": "com.acme.premium.annual",
            "store": "apple",
            "status": "active",
            "periodType": "normal",
            "purchasedAt": "2026-12-01T10:05:00Z",
            "originalPurchasedAt": "2026-12-01T10:05:00Z",
            "expiresAt": "2027-12-01T10:05:00Z",
            "willRenew": true,
            "isSandbox": false,
            "priceMicros": 59990000,
            "currency": "USD"
          }
        ],
        "nonSubscriptions": [
          { "productId": "com.acme.coins.100", "store": "google", "purchasedAt": "2026-12-03T08:00:00Z", "transactionId": "GPA.1234-5678", "isSandbox": false }
        ]
      }
    }
    """#

    /// Sözleşme 3.4 örnek yanıtı.
    static let offeringsJSON = #"""
    {
      "currentOfferingId": "default",
      "offerings": [
        {
          "identifier": "default",
          "description": "Standart teklif",
          "metadata": {},
          "packages": [
            { "identifier": "$annual", "platformProductIds": { "apple": "com.acme.premium.annual", "google": "premium_annual:annual-base" } },
            { "identifier": "$monthly", "platformProductIds": { "apple": "com.acme.premium.monthly", "google": "premium_monthly:monthly-base" } }
          ]
        }
      ]
    }
    """#

    /// Sözleşme 1 örnek hata gövdesi.
    static let validationErrorJSON = #"""
    { "status": 422, "code": "validation_failed", "title": "Unprocessable Entity", "detail": "", "fields": { "appUserId": "required" }, "trace_id": "6a94…" }
    """#

    /// Verilen kullanıcı için abone yanıtı üretir.
    static func subscriber(
        appUserID: String,
        premiumActive: Bool = false,
        requestedAt: String = "2026-12-12T09:30:00Z",
        extra: String = ""
    ) -> String {
        let entitlements = premiumActive ? #"""
        "premium": { "identifier": "premium", "isActive": true, "productId": "com.acme.premium.annual", "store": "apple",
                     "periodType": "normal", "purchasedAt": "2026-12-01T10:05:00Z", "expiresAt": "2027-12-01T10:05:00Z",
                     "willRenew": true, "isSandbox": true, "billingIssueDetectedAt": null, "unsubscribeDetectedAt": null }
        """# : ""
        let escaped = appUserID.replacingOccurrences(of: "\"", with: "\\\"")
        return """
        { "subscriber": { "appUserId": "\(escaped)", "originalAppUserId": "\(escaped)", "firstSeenAt": "2026-12-01T10:00:00Z",
          "requestedAt": "\(requestedAt)", "managementUrl": null, "entitlements": { \(entitlements) },
          "subscriptions": [], "nonSubscriptions": [] }\(extra) }
        """
    }

    static func errorBody(status: Int, code: String, traceId: String = "trace-1") -> String {
        #"{ "status": \#(status), "code": "\#(code)", "title": "Hata", "detail": "ayrıntı", "trace_id": "\#(traceId)" }"#
    }
}

// MARK: - Olay günlüğü (sıra testleri için)

final class EventLog: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String] = []

    func append(_ event: String) {
        lock.lock()
        storage.append(event)
        lock.unlock()
    }

    var events: [String] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}

// MARK: - Sahte ağ katmanı

final class MockTransport: HTTPTransport, @unchecked Sendable {
    typealias Handler = @Sendable (HTTPRequest) throws -> HTTPResponse

    private let lock = NSLock()
    private var handler: Handler
    private var recorded: [HTTPRequest] = []
    let log: EventLog?

    init(log: EventLog? = nil, handler: @escaping Handler) {
        self.log = log
        self.handler = handler
    }

    /// Sırayla verilen yanıtları döndürür; liste bitince son yanıt tekrarlanır.
    convenience init(log: EventLog? = nil, responses: [Result<HTTPResponse, URLError>]) {
        let queue = ResponseQueue(responses)
        self.init(log: log) { _ in try queue.next() }
    }

    func setHandler(_ handler: @escaping Handler) {
        lock.lock()
        self.handler = handler
        lock.unlock()
    }

    var requests: [HTTPRequest] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        let handler = lock.withLock {
            recorded.append(request)
            return self.handler
        }
        log?.append("http \(request.method) \(request.url.path)")
        return try handler(request)
    }
}

final class ResponseQueue: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [Result<HTTPResponse, URLError>]

    init(_ items: [Result<HTTPResponse, URLError>]) {
        self.items = items
    }

    func next() throws -> HTTPResponse {
        lock.lock()
        defer { lock.unlock() }
        let item = items.count > 1 ? items.removeFirst() : items[0]
        return try item.get()
    }
}

extension HTTPResponse {
    static func json(_ status: Int, _ body: String, headers: [String: String] = [:]) -> HTTPResponse {
        HTTPResponse(statusCode: status, headers: headers, body: Data(body.utf8))
    }
}

func jsonObject(_ data: Data?) -> [String: Any] {
    guard let data, let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
    return object
}

// MARK: - Sahte mağaza

final class FakeStore: StoreKitClient, @unchecked Sendable {
    private let lock = NSLock()
    private let log: EventLog
    private var availableProducts: [StoreProduct]
    private var nextOutcome: FakeOutcome = .success(id: "1000", productID: "com.acme.premium.annual")
    private var entitlementTransactions: [(id: String, productID: String)] = []
    private var finished: [String] = []
    private var purchaseOptions: [StorePurchaseOptions] = []
    private var latestTransactions: [String: UInt64] = [:]
    private var productRequests = 0
    private var unfinished: [(id: String, productID: String)] = []
    private var details: StoreTransactionDetails?
    private var syncResult: Result<Void, any Error> = .success(())
    private var syncCalls = 0
    private let updates: AsyncStream<StoreTransaction>
    private let updatesContinuation: AsyncStream<StoreTransaction>.Continuation
    private let intents: AsyncStream<StorePurchaseIntent>
    private let intentsContinuation: AsyncStream<StorePurchaseIntent>.Continuation

    enum FakeOutcome {
        case success(id: String, productID: String)
        case cancelled
        case pending
        /// StoreKit'in fırlattığı hata; gerçek mağaza katmanıyla aynı eşlemeden geçer.
        case failure(any Error)
    }

    init(log: EventLog, products: [StoreProduct] = FakeStore.defaultProducts) {
        self.log = log
        self.availableProducts = products
        (updates, updatesContinuation) = AsyncStream<StoreTransaction>.makeStream()
        (intents, intentsContinuation) = AsyncStream<StorePurchaseIntent>.makeStream()
    }

    static let defaultProducts: [StoreProduct] = [
        StoreProduct(
            productIdentifier: "com.acme.premium.annual",
            localizedTitle: "Premium Yıllık",
            localizedDescription: "Bir yıl premium",
            price: Decimal(string: "59.99")!,
            localizedPriceString: "$59.99",
            currencyCode: "USD"
        ),
    ]

    func setOutcome(_ outcome: FakeOutcome) {
        lock.lock(); nextOutcome = outcome; lock.unlock()
    }

    func setEntitlements(_ items: [(id: String, productID: String)]) {
        lock.lock(); entitlementTransactions = items; lock.unlock()
    }

    var finishedIDs: [String] {
        lock.lock(); defer { lock.unlock() }; return finished
    }

    func emitUpdate(id: String, productID: String) {
        updatesContinuation.yield(makeTransaction(id: id, productID: productID))
    }

    func setUnfinished(_ items: [(id: String, productID: String)]) {
        lock.lock(); unfinished = items; lock.unlock()
    }

    /// Sonraki işlemlerin StoreKit'te doğrulanmış alanları; `nil` ise doğrulama başarısızdır.
    func setVerifiedDetails(_ value: StoreTransactionDetails?) {
        lock.withLock { details = value }
    }

    func emitIntent(_ intent: StorePurchaseIntent) {
        intentsContinuation.yield(intent)
    }

    func setSyncResult(_ result: Result<Void, any Error>) {
        lock.lock(); syncResult = result; lock.unlock()
    }

    /// `syncWithAppStore()` kaç kez çağrıldı?
    var syncCallCount: Int {
        lock.lock(); defer { lock.unlock() }; return syncCalls
    }

    func makeTransaction(id: String, productID: String) -> StoreTransaction {
        let details = lock.withLock { self.details }
        return StoreTransaction(id: id, productID: productID, jwsRepresentation: "jws-\(id)", verifiedDetails: details) { [weak self] in
            guard let self else { return }
            self.lock.withLock { self.finished.append(id) }
            self.log.append("finish \(id)")
        }
    }

    /// `purchase` çağrılarında verilen seçenekler (sırayla).
    var receivedOptions: [StorePurchaseOptions] {
        lock.lock(); defer { lock.unlock() }; return purchaseOptions
    }

    /// `products(for:)` kaç kez çağrıldı?
    var productRequestCount: Int {
        lock.lock(); defer { lock.unlock() }; return productRequests
    }

    func setLatestTransaction(_ id: UInt64, for productID: String) {
        lock.lock(); latestTransactions[productID] = id; lock.unlock()
    }

    func products(for identifiers: Set<String>) async throws -> [StoreProduct] {
        lock.withLock {
            productRequests += 1
            return availableProducts.filter { identifiers.contains($0.productIdentifier) }
        }
    }

    func latestTransactionID(for productID: String) async -> UInt64? {
        lock.withLock { latestTransactions[productID] }
    }

    func purchase(_ product: StoreProduct, options: StorePurchaseOptions) async throws -> StorePurchaseOutcome {
        let outcome = lock.withLock {
            purchaseOptions.append(options)
            return nextOutcome
        }
        log.append("purchase \(product.productIdentifier)")
        switch outcome {
        case .success(let id, let productID):
            return .success(makeTransaction(id: id, productID: productID))
        case .cancelled:
            return .userCancelled
        case .pending:
            return .pending
        case .failure(let error):
            throw StoreFailure.monaryoError(for: error)
        }
    }

    func unfinishedTransactions() async -> [StoreTransaction] {
        let items = lock.withLock { unfinished }
        return items.map { makeTransaction(id: $0.id, productID: $0.productID) }
    }

    func purchaseIntents() -> AsyncStream<StorePurchaseIntent> {
        intents
    }

    func syncWithAppStore() async throws {
        let result = lock.withLock {
            syncCalls += 1
            return syncResult
        }
        log.append("sync")
        do {
            try result.get()
        } catch {
            throw StoreFailure.monaryoError(for: error)
        }
    }

    func currentEntitlements() async -> [StoreTransaction] {
        let items = lock.withLock { entitlementTransactions }
        return items.map { makeTransaction(id: $0.id, productID: $0.productID) }
    }

    func transaction(id: String, productID: String?) async -> StoreTransaction? {
        let match = lock.withLock { entitlementTransactions.first { $0.id == id } ?? entitlementTransactions.first { $0.productID == productID } }
        return match.map { makeTransaction(id: $0.id, productID: $0.productID) }
    }

    func transactionUpdates() -> AsyncStream<StoreTransaction> {
        updates
    }
}

// MARK: - Bellek içi depo ve saat

final class InMemoryKeyValueStore: KeyValueStore, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: Any] = [:]

    func string(forKey key: String) -> String? { lock.lock(); defer { lock.unlock() }; return values[key] as? String }
    func data(forKey key: String) -> Data? { lock.lock(); defer { lock.unlock() }; return values[key] as? Data }
    func set(_ value: String, forKey key: String) { lock.lock(); values[key] = value; lock.unlock() }
    func set(_ value: Data, forKey key: String) { lock.lock(); values[key] = value; lock.unlock() }
    func removeValue(forKey key: String) { lock.lock(); values[key] = nil; lock.unlock() }
}

final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init(_ date: Date = Date(timeIntervalSince1970: 1_800_000_000)) {
        current = date
    }

    var now: Date { lock.lock(); defer { lock.unlock() }; return current }

    func advance(by seconds: TimeInterval) {
        lock.lock(); current = current.addingTimeInterval(seconds); lock.unlock()
    }
}

final class SleepRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [UInt64] = []

    var sleeps: [UInt64] { lock.lock(); defer { lock.unlock() }; return values }

    func record(_ value: UInt64) { lock.lock(); values.append(value); lock.unlock() }
}

// MARK: - Fabrika

struct TestEnvironment {
    let monaryo: Monaryo
    let transport: MockTransport
    let store: FakeStore
    let keyValueStore: InMemoryKeyValueStore
    let clock: TestClock
    let sleeps: SleepRecorder
    let log: EventLog
}

func makeEnvironment(
    appUserID: String? = nil,
    keyValueStore: InMemoryKeyValueStore = InMemoryKeyValueStore(),
    observeUpdates: Bool = false,
    products: [StoreProduct] = FakeStore.defaultProducts,
    deviceContext: DeviceContext = .empty,
    clock: TestClock = TestClock(),
    entitlementVerification: EntitlementVerificationMode = .informational,
    signingPublicKeys: [String]? = nil,
    useTestStore: Bool = false,
    observerMode: Bool = false,
    offlinePurchaseAccess: Bool? = nil,
    purchaseIntentHandler: PurchaseIntentHandler? = nil,
    appleAdsToken: @escaping @Sendable () throws -> String = { "test-token" },
    flushesAttemptEvents: Bool = false,
    unfinished: [(id: String, productID: String)] = [],
    baseURL: URL = URL(string: "https://api.test.monaryo.com")!,
    handler: @escaping MockTransport.Handler
) throws -> TestEnvironment {
    let log = EventLog()
    let transport = MockTransport(log: log, handler: handler)
    let store = FakeStore(log: log, products: products)
    // Açılış taraması Monaryo oluşturulurken başlar; bitirilmemiş işlemler önceden yerleştirilir.
    store.setUnfinished(unfinished)
    let sleeps = SleepRecorder()
    let monaryo = try Monaryo(
        apiKey: "mpk_test_123",
        appUserID: appUserID,
        baseURL: baseURL,
        transport: transport,
        store: store,
        keyValueStore: keyValueStore,
        sleep: { sleeps.record($0) },
        now: { clock.now },
        deviceContext: deviceContext,
        observeTransactionUpdates: observeUpdates,
        entitlementVerification: entitlementVerification,
        signingPublicKeys: signingPublicKeys,
        useTestStore: useTestStore,
        observerMode: observerMode,
        offlinePurchaseAccess: offlinePurchaseAccess,
        purchaseIntentHandler: purchaseIntentHandler,
        appleAdsToken: appleAdsToken,
        // Satın alma denemesi olayları beklenmeden gönderilir; istek sırasını sınayan testler kuyruğu kendisi boşaltır.
        flushesAttemptEvents: flushesAttemptEvents,
        retriesProvisional: false
    )
    return TestEnvironment(
        monaryo: monaryo,
        transport: transport,
        store: store,
        keyValueStore: keyValueStore,
        clock: clock,
        sleeps: sleeps,
        log: log
    )
}

extension TestEnvironment {
    /// Gönderilmeyi bekleyen olaylar (eskiden yeniye).
    var queuedEvents: [PaywallEventPayload] {
        PaywallEventQueue(store: keyValueStore).load()
    }
}

/// Koşul sağlanana kadar (en çok ~2 sn) bekler.
func waitUntil(_ condition: @Sendable () -> Bool) async {
    for _ in 0..<200 {
        if condition() { return }
        try? await Task.sleep(nanoseconds: 10_000_000)
    }
}

// MARK: - Yanıt imzası (sözleşme 3.7)

/// `contracts/examples/sdk-signature-v1.vectors.json` test vektörleri.
struct SignatureVectors: Decodable {
    struct Case: Decodable {
        let name: String
        let method: String
        let pathAndQuery: String
        let nonce: String
        let status: Int
        let timestamp: String
        let body: String
        let bodySha256: String
        let message: String
        let signature: String
        let keyId: String
        let valid: Bool
    }

    let cases: [Case]
    let keyId: String
    let publicKey: String
    let testSeed: String
    let timestamp: String

    /// Sözleşme deposundaki vektör dosyası (monaryo/contracts/examples).
    static func load() throws -> SignatureVectors {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("contracts/examples/sdk-signature-v1.vectors.json")
        return try JSONDecoder().decode(SignatureVectors.self, from: Data(contentsOf: url))
    }

    /// Vektör zaman damgası anına ayarlı saat.
    var date: Date {
        Date(timeIntervalSince1970: (Double(timestamp) ?? 0) / 1000)
    }
}

/// Test tohumuyla yanıtları imzalayan sahte Monaryo sunucusu.
struct TestSigner: Sendable {
    let privateKey: Curve25519.Signing.PrivateKey
    let keyID: String
    let publicKeyBase64: String

    init(seedBase64: String) throws {
        privateKey = try Curve25519.Signing.PrivateKey(rawRepresentation: Data(base64Encoded: seedBase64)!)
        let publicKey = privateKey.publicKey.rawRepresentation
        keyID = ResponseSignature.keyID(for: publicKey)
        publicKeyBase64 = publicKey.base64EncodedString()
    }

    /// Rastgele yeni bir anahtar (döndürme testleri için).
    init() {
        privateKey = Curve25519.Signing.PrivateKey()
        let publicKey = privateKey.publicKey.rawRepresentation
        keyID = ResponseSignature.keyID(for: publicKey)
        publicKeyBase64 = publicKey.base64EncodedString()
    }

    /// İsteğe karşılık imzalı yanıt üretir; isteğin nonce'u iletiye girer.
    func respond(
        to request: HTTPRequest,
        status: Int,
        body: String,
        at date: Date,
        nonceOverride: String? = nil,
        headers extra: [String: String] = [:]
    ) -> HTTPResponse {
        let timestamp = String(Int64((date.timeIntervalSince1970 * 1000).rounded()))
        let data = Data(body.utf8)
        let message = ResponseSignature.message(
            keyID: keyID,
            nonce: nonceOverride ?? request.headers[ResponseSignature.nonceHeader],
            method: request.method,
            pathAndQuery: ResponseSignature.pathAndQuery(of: request.url),
            status: status,
            timestamp: timestamp,
            body: data
        )
        let signature = (try? privateKey.signature(for: message)) ?? Data()
        var headers = extra
        headers[ResponseSignature.signatureHeader] = signature.base64EncodedString()
        headers[ResponseSignature.keyIDHeader] = keyID
        headers[ResponseSignature.timestampHeader] = timestamp
        return HTTPResponse(statusCode: status, headers: headers, body: data)
    }

    /// `GET /sdk/v1/keys` yanıtı.
    func keysResponse(including others: [TestSigner] = []) -> HTTPResponse {
        let keys = ([self] + others).map {
            #"{ "keyId": "\#($0.keyID)", "algorithm": "Ed25519", "publicKey": "\#($0.publicKeyBase64)" }"#
        }
        return .json(200, #"{ "signatureVersion": "monaryo-sdk-signature-v1", "keys": [\#(keys.joined(separator: ","))] }"#)
    }
}
