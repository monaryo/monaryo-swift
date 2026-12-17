import Foundation
import StoreKit

/// Monaryo SDK'sının giriş noktası.
///
/// ```swift
/// try Monaryo.configure(apiKey: "mpk_...")
/// let info = try await Monaryo.shared.customerInfo()
/// ```
public final class Monaryo: Sendable {
    /// Varsayılan API adresi.
    public static let defaultBaseURL: URL = {
        guard let url = URL(string: "https://api.monaryo.com") else {
            preconditionFailure("Varsayılan Monaryo adresi geçersiz.")
        }
        return url
    }()

    /// SDK sürümü.
    public static let sdkVersion = APIClient.sdkVersion

    private static let sharedStorage = SharedInstanceStorage()

    /// `configure` ile oluşturulan örnek. `configure` çağrılmadan erişmek programlama hatasıdır.
    public static var shared: Monaryo {
        guard let instance = sharedStorage.instance else {
            preconditionFailure("Monaryo.shared kullanılmadan önce Monaryo.configure(apiKey:) çağrılmalıdır.")
        }
        return instance
    }

    /// `configure` çağrıldı mı?
    public static var isConfigured: Bool {
        sharedStorage.instance != nil
    }

    /// SDK'yı yapılandırır ve `Monaryo.shared` örneğini oluşturur.
    ///
    /// - Parameters:
    ///   - apiKey: Herkese açık anahtar (`mpk_`). Gizli anahtar (`msk_`) reddedilir.
    ///   - appUserID: Kendi kullanıcı kimliğiniz. Verilmezse cihazda saklanan kimlik, o da yoksa
    ///     yeni bir `$anon:<uuid>` kimliği kullanılır.
    ///   - baseURL: API adresi. Varsayılan `https://api.monaryo.com`.
    ///   - entitlementVerification: Yanıt imzası doğrulama kipi (sözleşme 3.7). Varsayılan `.informational`.
    ///   - signingPublicKeys: Uygulamaya gömülü Ed25519 açık anahtarları (32 bayt, standart base64). Verilirse
    ///     yalnız bunlar kullanılır; verilmezse anahtarlar `GET /sdk/v1/keys` ile alınıp cihazda saklanır.
    ///   - useTestStore: `true` ise gerçek mağaza çağrılmaz; teklifler fiyatsız Test Store ürünleriyle döner ve
    ///     satın almalar Monaryo Test Store'una yazılır (sözleşme 3.9). Yalnız geliştirme ve test içindir.
    ///   - observerMode: `true` ise satın almayı uygulamanın kendi StoreKit kodu yapar ve `finish()` çağrısı uygulamada
    ///     kalır; SDK işlemleri yalnız Monaryo'ya bildirir (`recordPurchase`, `syncPurchases`). `useTestStore` ile birlikte
    ///     kullanılamaz.
    ///   - offlinePurchaseAccess: Monaryo sunucusuna ulaşılamazken (ağ hatası ya da 5xx) yapılan satın alma, StoreKit'in
    ///     cihazda doğruladığı işlemle en çok 3 gün geçici hak açsın mı (sözleşme 7.7)? Verilmezse `.informational` kipinde
    ///     açık, `.enforced` kipinde kapalıdır; `.disabled` kipinde, gözlemci kipinde ve Test Store'da hiç çalışmaz.
    ///   - purchaseIntentHandler: App Store'dan başlatılan satın almalarda (`PurchaseIntent`, iOS 16.4+ / macOS 14.4+)
    ///     çağrılır. Verilmezse ya da `.purchaseNow` dönerse SDK satın almayı hemen tamamlar; `.deferPurchase` dönerse
    ///     uygulama sonra `purchase(intent:)` çağırır. Gözlemci kipinde ve Test Store'da SDK bu satın almaları dinlemez.
    /// - Throws: Anahtar, kimlik, adres, gömülü imza anahtarı ya da kip birleşimi geçersizse
    ///   `MonaryoError.invalidConfiguration`.
    @discardableResult
    public static func configure(
        apiKey: String,
        appUserID: String? = nil,
        baseURL: URL = Monaryo.defaultBaseURL,
        entitlementVerification: EntitlementVerificationMode = .informational,
        signingPublicKeys: [String]? = nil,
        useTestStore: Bool = false,
        observerMode: Bool = false,
        offlinePurchaseAccess: Bool? = nil,
        purchaseIntentHandler: PurchaseIntentHandler? = nil
    ) throws -> Monaryo {
        let instance = try Monaryo(
            apiKey: apiKey,
            appUserID: appUserID,
            baseURL: baseURL,
            transport: URLSessionTransport(),
            store: StoreKit2Client(),
            keyValueStore: UserDefaultsStore(),
            deviceContext: .current(),
            observeTransactionUpdates: !useTestStore,
            entitlementVerification: entitlementVerification,
            signingPublicKeys: signingPublicKeys,
            useTestStore: useTestStore,
            observerMode: observerMode,
            offlinePurchaseAccess: offlinePurchaseAccess,
            purchaseIntentHandler: purchaseIntentHandler
        )
        sharedStorage.replace(with: instance)?.shutdown()
        return instance
    }

    /// Bir kullanıcının satın almalarında StoreKit'e verilen `appAccountToken` değeri (sözleşme 7.6).
    ///
    /// SDK bunu her satın almada kendisi gönderir. Gözlemci kipinde satın almayı kendi kodunuzla yapıyorsanız aynı değeri
    /// `Product.PurchaseOption.appAccountToken(_:)` ile verin; böylece uygulama dışında tamamlanan satın almalar (teklif
    /// kodu, onay bekleyen ödeme) mağaza bildirimiyle doğru aboneye yazılır.
    public static func appAccountToken(forAppUserID appUserID: String) -> UUID {
        AppAccountToken.derive(appUserID: appUserID)
    }

    private let core: MonaryoCore
    private let broadcaster: CustomerInfoBroadcaster
    private let appleAdsToken: @Sendable () throws -> String
    /// `Transaction.updates` ve `PurchaseIntent.intents` dinleyicileri.
    private let backgroundTasks: [Task<Void, Never>]
    /// Paywall yerel ayar seçimi için cihazın birincil dil etiketi.
    let preferredLanguage: String?
    /// Geri sayım başlangıçları, çıkış teklifi gösterimleri ve özel değişkenler.
    let paywallState: PaywallStateStore
    /// Paywall görünürlük koşullarının karşılaştırdığı ülke; teklif isteğinde gönderilenle aynıdır.
    let paywallCountry: String?
    /// Yanıt imzası doğrulama kipi.
    public let entitlementVerification: EntitlementVerificationMode
    /// Satın almalar Monaryo Test Store'una mı yazılıyor?
    public let usesTestStore: Bool
    /// Gözlemci kipi açık mı (satın almayı uygulama mı yapıyor)?
    public let observerMode: Bool

    init(
        apiKey: String,
        appUserID: String?,
        baseURL: URL,
        transport: any HTTPTransport,
        store: any StoreKitClient,
        keyValueStore: any KeyValueStore,
        sleep: @escaping APIClient.Sleeper = { try await Task.sleep(nanoseconds: $0) },
        now: @escaping @Sendable () -> Date = { Date() },
        deviceContext: DeviceContext = .empty,
        observeTransactionUpdates: Bool,
        entitlementVerification: EntitlementVerificationMode = .informational,
        signingPublicKeys: [String]? = nil,
        useTestStore: Bool = false,
        observerMode: Bool = false,
        offlinePurchaseAccess: Bool? = nil,
        purchaseIntentHandler: PurchaseIntentHandler? = nil,
        appleAdsToken: @escaping @Sendable () throws -> String = AppleAdsToken.fetch,
        flushesAttemptEvents: Bool = true,
        retriesProvisional: Bool = true
    ) throws {
        try Validation.validateAPIKey(apiKey)
        try Validation.validateBaseURL(baseURL)
        guard !(useTestStore && observerMode) else {
            throw MonaryoError.invalidConfiguration(
                reason: "observerMode ile useTestStore birlikte kullanılamaz: gözlemci kipinde SDK satın alma yapmaz."
            )
        }
        let embeddedKeys = try SigningKeyResolver.embeddedKeyMap(signingPublicKeys)

        let identity = IdentityStore(store: keyValueStore)
        let resolvedID: String
        if let appUserID {
            try Validation.validateAppUserID(appUserID)
            resolvedID = appUserID
        } else {
            resolvedID = identity.load() ?? IdentityStore.makeAnonymousID()
        }
        identity.save(resolvedID)

        let keyResolver = SigningKeyResolver(embeddedKeys: embeddedKeys, store: keyValueStore, now: now) {
            try await APIClient.fetchSigningKeys(apiKey: apiKey, baseURL: baseURL, transport: transport, sleep: sleep)
        }
        let verifier = ResponseVerifier(mode: entitlementVerification, keys: keyResolver, now: now)

        let broadcaster = CustomerInfoBroadcaster()
        let core = MonaryoCore(
            appUserID: resolvedID,
            api: APIClient(apiKey: apiKey, baseURL: baseURL, transport: transport, sleep: sleep, verifier: verifier),
            store: store,
            identity: identity,
            cache: CustomerInfoCache(store: keyValueStore),
            offeringsCache: OfferingsCache(store: keyValueStore),
            eventQueue: PaywallEventQueue(store: keyValueStore),
            pendingPurchases: PendingPurchaseStore(store: keyValueStore),
            provisional: ProvisionalAccess(
                // `enforced` yalnız sunucunun imzaladığı hakka güvenmeyi seçer; `disabled` kipinde eşleme doğrulanamaz.
                isEnabled: entitlementVerification != .disabled && !observerMode && !useTestStore
                    && (offlinePurchaseAccess ?? (entitlementVerification == .informational)),
                store: keyValueStore
            ),
            deviceContext: deviceContext,
            broadcaster: broadcaster,
            now: now,
            useTestStore: useTestStore,
            observerMode: observerMode,
            flushesAttemptEvents: flushesAttemptEvents,
            retriesProvisional: retriesProvisional
        )
        self.core = core
        self.appleAdsToken = appleAdsToken
        self.broadcaster = broadcaster
        self.preferredLanguage = deviceContext.preferredLanguage
        self.paywallState = PaywallStateStore(store: keyValueStore, now: now)
        self.paywallCountry = deviceContext.countryCode
        self.entitlementVerification = entitlementVerification
        self.usesTestStore = useTestStore
        self.observerMode = observerMode

        // Önceki oturumdan kalan paywall olayları varsa gönderilmeye çalışılır.
        if !PaywallEventQueue(store: keyValueStore).load().isEmpty {
            Task { await core.flushEvents() }
        }

        var tasks: [Task<Void, Never>] = []
        if observeTransactionUpdates {
            tasks.append(Task { [core, store] in
                // Akış taramadan önce açılır; tarama sürerken gelen işlemler kaçmaz.
                let updates = store.transactionUpdates()
                // Önceki oturumda Monaryo'ya bildirilemeyen işlemler (ağ yoktu, uygulama kapandı) burada tamamlanır.
                var reported: Set<String> = []
                for transaction in await store.unfinishedTransactions() {
                    if await core.handleTransactionUpdate(transaction) {
                        reported.insert(transaction.jwsRepresentation)
                    }
                }
                for await transaction in updates {
                    // StoreKit bitirilmemiş işlemleri açılışta bu akıştan da iletir; az önce bildirilen yinelenmez.
                    if reported.remove(transaction.jwsRepresentation) != nil { continue }
                    await core.handleTransactionUpdate(transaction)
                }
            })
            // Gözlemci kipinde satın almayı uygulama yapar; App Store'dan başlatılanlar da onundur.
            if !observerMode {
                tasks.append(Task { [core, store] in
                    let logger = MonaryoLogger(category: "Monaryo")
                    for await intent in store.purchaseIntents() {
                        let decision = await purchaseIntentHandler?(intent) ?? .purchaseNow
                        guard decision == .purchaseNow else {
                            logger.debug("App Store'dan başlatılan satın alma uygulamaya bırakıldı.")
                            continue
                        }
                        do {
                            _ = try await core.purchase(intent: intent)
                        } catch MonaryoError.purchaseCancelled, MonaryoError.paymentPending {
                            logger.debug("App Store'dan başlatılan satın alma tamamlanmadı (vazgeçildi ya da onay bekliyor).")
                        } catch {
                            logger.error("App Store'dan başlatılan satın alma tamamlanamadı: \(MonaryoLogger.describe(error))")
                        }
                    }
                })
            }
        }
        backgroundTasks = tasks
    }

    deinit {
        backgroundTasks.forEach { $0.cancel() }
    }

    /// Örnek değiştirildiğinde dinleyicileri ve mağaza görevlerini kapatır.
    func shutdown() {
        backgroundTasks.forEach { $0.cancel() }
        broadcaster.finishAll()
        Task { [core] in await core.shutdown() }
    }

    // MARK: - Genel API

    /// Geçerli kullanıcı kimliği.
    public var appUserID: String {
        get async { await core.appUserID }
    }

    /// Geçerli kullanıcı anonim mi (`$anon:` ile başlıyor mu)?
    public var isAnonymous: Bool {
        get async { await core.isAnonymous }
    }

    /// `CustomerInfo` her değiştiğinde değer üreten akış. Bilinen son değer varsa hemen iletilir.
    /// Her erişim yeni ve bağımsız bir akış döndürür.
    public var customerInfoStream: AsyncStream<CustomerInfo> {
        broadcaster.makeStream()
    }

    /// Abonenin güncel haklarını döndürür. Önbellek 5 dakikadan tazeyse ağa çıkılmaz; ağ yoksa
    /// önbellekteki son değer döner.
    ///
    /// - Parameter forceRefresh: `true` ise önbellek tazeliğine bakılmadan sunucuya gidilir.
    public func customerInfo(forceRefresh: Bool = false) async throws -> CustomerInfo {
        try await core.customerInfo(forceRefresh: forceRefresh)
    }

    /// Geçerli kullanıcının cihazda saklanan son bilgisi; ağa çıkılmaz ve tazeliğine bakılmaz. Kayıt yoksa `nil`.
    public var cachedCustomerInfo: CustomerInfo? {
        get async { await core.cachedCustomerInfo }
    }

    /// Teklifleri StoreKit ürünleriyle eşleştirip yerel fiyatlarıyla döndürür.
    public func offerings() async throws -> Offerings {
        try await core.offerings()
    }

    /// Bir yerleşimin (placement) tekliflerini döndürür: `current`, konsolda bu yerleşime atanmış tekliftir ve `paywall`
    /// alanı yerleşimi taşır. Son başarılı yanıt yerleşim başına saklanır ve ağ yoksa kullanılır.
    ///
    /// - Parameter placement: Konsoldaki yerleşim anahtarı (ör. `onboarding`); `nil` ise `offerings()` ile aynıdır.
    /// - Throws: Anahtar boşsa `client` hatası `validation_failed`.
    public func offerings(placement: String?) async throws -> Offerings {
        try await core.offerings(placement: placement)
    }

    // MARK: - Karşılama akışları (sözleşme 7.4)

    /// Yayındaki karşılama akışını indirir. Önbelleğe alınmaz.
    ///
    /// - Parameter flowID: Konsoldaki akış kimliği (ör. `onboarding`).
    /// - Throws: Kimlik biçimi geçersizse istek gönderilmeden `validation_failed`; akış yayında değilse `flow_not_found`; ağ
    ///   yoksa `network_error`; belge bu SDK ile çizilemiyorsa `decoding_failed`. Uygulama kendi ilk ekranıyla sürebilir.
    public func getFlow(_ flowID: String) async throws -> MonaryoFlow {
        try await core.getFlow(flowID)
    }

    /// Akışı indirir, en üstteki ekranın üzerinde tam ekran (macOS'ta sayfa olarak) açar ve kapanınca sonucunu döndürür.
    ///
    /// ```swift
    /// let result = try await Monaryo.shared.presentFlow("onboarding")
    /// if result.status == .completed { print(result.answers) }
    /// ```
    ///
    /// - Throws: `getFlow(_:)` hataları ve etkin pencere yoksa `presentation_unavailable`.
    @MainActor
    @discardableResult
    public func presentFlow(_ flowID: String, options: FlowOptions = FlowOptions()) async throws -> FlowResult {
        let flow = try await getFlow(flowID)
        return try await FlowPresenter.present(flow, monaryo: self, options: options)
    }

    /// Akış olaylarını yalnız kalıcı kuyruğa ekler; ağ beklenmez.
    func enqueueFlowEvents(_ drafts: [FlowEventDraft]) async {
        await core.enqueueFlowEvents(drafts)
    }

    // MARK: - Paywall değişkenleri

    /// Paywall metinlerindeki özel değişkenlerin (`{{custom.ad}}`) değerlerini verir; sonraki çağrı öncekinin yerine geçer.
    /// Değer verilmeyen değişkende belgenin varsayılan metni yazılır.
    ///
    /// Değerler düz metindir (denetim ve yazı yönü karakterleri ayıklanır, en çok 200 karakter), yalnız bellekte tutulur,
    /// sunucuya gönderilmez ve `logOut()` ile silinir. Adı küçük harfle başlamayan, harf, rakam ve `_` dışında karakter
    /// içeren ya da 32 karakterden uzun olan değişken yok sayılır. Açık paywall'u değiştirmez; göstermeden önce çağırın.
    public func setPaywallVariables(_ variables: [String: String]) {
        paywallState.variables = PaywallVariables.sanitize(variables)
    }

    // MARK: - Müşteri merkezi (sözleşme 3.14)

    func customerCenter(target: CustomerCenterTarget, locale: String?, sessionID: String) async throws -> CustomerCenterConfig {
        try await core.customerCenter(target: target, locale: locale, sessionID: sessionID)
    }

    /// Müşteri merkezi olaylarını yalnız kalıcı kuyruğa ekler; ağ beklenmez.
    func enqueueCustomerCenterEvents(_ drafts: [CustomerCenterEventDraft]) async {
        await core.enqueueCustomerCenterEvents(drafts)
    }

    func claimCustomerCenterAccess(target: CustomerCenterTarget, offerID: String, sessionID: String) async throws -> CustomerInfo {
        try await core.claimCustomerCenterAccess(target: target, offerID: offerID, sessionID: sessionID)
    }

    func purchase(productID: String, offerIdentifier: String? = nil, kind: StoreOffer.Kind? = nil) async throws -> PurchaseResult {
        try await core.purchase(productID: productID, offerIdentifier: offerIdentifier, kind: kind)
    }

    // MARK: - Paywall olayları

    /// Paywall olayını kuyruğa ekler ve göndermeyi dener (sözleşme 3.6).
    func trackPaywallEvent(_ draft: PaywallEventDraft) async {
        await core.trackPaywallEvent(draft)
    }

    /// Paywall olayını yalnız kalıcı kuyruğa ekler; ağ beklenmez.
    func enqueuePaywallEvent(_ draft: PaywallEventDraft) async {
        await core.enqueuePaywallEvent(draft)
    }

    /// Kendi paywall'unu çizen uygulamalar için paywall olayı bildirir (sözleşme 3.6); `PaywallView` bunu kendisi yapar.
    ///
    /// Olay önce cihazda saklanır; ağ yoksa sonra aynı kimlikle yeniden gönderilir. Teklifte paywall yoksa olay üretilmez.
    ///
    /// - Parameter packageID: `.purchaseStarted` için zorunlu paket kimliği.
    /// - Throws: `.purchaseStarted` olayında `packageID` yoksa `client` hatası `validation_failed`.
    public func trackPaywallEvent(_ type: PaywallEventType, offering: Offering, packageID: String? = nil) async throws {
        if type == .purchaseStarted, packageID?.isEmpty ?? true {
            throw MonaryoError.client(.init(
                code: .validationFailed,
                message: "purchase_started olayında packageID zorunludur."
            ))
        }
        guard let paywall = offering.paywall else { return }
        await core.trackPaywallEvent(PaywallEventDraft(type: type, offering: offering, paywall: paywall, packageId: packageID))
    }

    /// Bekleyen paywall ve akış olaylarını göndermeyi dener. Olaylar kendiliğinden de gönderilir; hata fırlatılmaz.
    public func flushPaywallEvents() async {
        await core.flushEvents()
    }

    /// Paketi satın alır, Monaryo'da doğrular ve yalnız Monaryo 200 döndürdükten sonra işlemi tamamlar.
    ///
    /// Denemenin sonucu (`purchase_completed`, `purchase_cancelled`, `purchase_pending`, `purchase_failed`) SDK
    /// tarafından Monaryo'ya bildirilir (sözleşme 3.6.1); ayrıca bir şey çağırmanız gerekmez.
    ///
    /// - Throws: Kullanıcı iptal ederse `MonaryoError.purchaseCancelled`, onay bekliyorsa
    ///   `MonaryoError.paymentPending`. Mağaza hatalarında (`store_error`) neden `failureReason`, mağazanın ham kodu
    ///   `storeCode` alanındadır (sözleşme 7.5).
    @discardableResult
    public func purchase(package: Package) async throws -> PurchaseResult {
        try await core.purchase(package: package)
    }

    /// Etkin aboneliği başka bir plana geçirir (yükseltme ya da düşürme).
    ///
    /// Apple'da değişimi App Store yönetir ve ek seçenek yoktur: eski ve yeni ürün aynı abonelik grubundaysa yükseltme
    /// hemen, düşürme dönem sonunda geçerli olur; farklı gruplardaysa iki abonelik birlikte sürer. Bu yüzden çağrı
    /// `purchase(package:)` ile aynı akışı başlatır. Android'deki değişim kipleri (`replacementMode`) burada yoktur.
    @discardableResult
    public func changeSubscription(to package: Package) async throws -> PurchaseResult {
        try await core.purchase(package: package)
    }

    // MARK: - Gözlemci kipi

    /// Uygulamanın `Product.purchase()` sonucunu Monaryo'ya bildirir. `finish()` çağrısı uygulamada kalır; tüketilebilir
    /// ürünlerde önce bu çağrıyı yapın, sonra işlemi bitirin.
    ///
    /// - Parameter presentedOfferingID: Satın almanın yapıldığı teklifin kimliği (raporlama için).
    /// - Returns: Güncel bilgi; kullanıcı vazgeçtiyse ya da ödeme onay bekliyorsa `nil`.
    /// - Throws: SDK gözlemci kipinde değilse `client` hatası `observer_mode_required`.
    @discardableResult
    public func recordPurchase(
        _ result: Product.PurchaseResult,
        presentedOfferingID: String? = nil
    ) async throws -> CustomerInfo? {
        guard case .success(let verification) = result else { return nil }
        return try await recordPurchase(verification, presentedOfferingID: presentedOfferingID)
    }

    /// Uygulamanın StoreKit 2 ile aldığı işlemi (ör. kendi `Transaction.updates` dinleyicisinden) bildirir.
    @discardableResult
    public func recordPurchase(
        _ verification: StoreKit.VerificationResult<Transaction>,
        presentedOfferingID: String? = nil
    ) async throws -> CustomerInfo {
        try await core.recordPurchase(StoreKit2Client.makeTransaction(verification), offeringID: presentedOfferingID)
    }

    /// StoreKit 1 işlemini bildirir. `paymentQueue(_:updatedTransactions:)` içinde `finishTransaction` çağrısından önce
    /// kullanın: bitirilen tüketilebilir ürünler cihazda bulunamaz.
    ///
    /// - Returns: Güncel bilgi; işlem `.purchased` ya da `.restored` durumunda değilse `nil`.
    @discardableResult
    public func recordPurchase(
        _ transaction: SKPaymentTransaction,
        presentedOfferingID: String? = nil
    ) async throws -> CustomerInfo? {
        guard [.purchased, .restored].contains(transaction.transactionState), let id = transaction.transactionIdentifier else {
            return nil
        }
        return try await recordPurchase(
            transactionID: id,
            productID: transaction.payment.productIdentifier,
            presentedOfferingID: presentedOfferingID
        )
    }

    /// İşlemi App Store işlem kimliğiyle bildirir (StoreKit nesnesine erişemeyen köprü kütüphaneleri için).
    ///
    /// - Parameter productID: Verilirse kimlik bulunamadığında ürünün son işlemi kullanılır.
    /// - Throws: İşlem cihazda yoksa `client` hatası `transaction_not_found`.
    @discardableResult
    public func recordPurchase(
        transactionID: String,
        productID: String? = nil,
        presentedOfferingID: String? = nil
    ) async throws -> CustomerInfo {
        try await core.recordPurchase(transactionID: transactionID, productID: productID, offeringID: presentedOfferingID)
    }

    /// Cihazdaki geçerli bütün işlemleri Monaryo'ya bildirir. Gözlemci kipinde işlemler bitirilmez; Monaryo'yu eklediğiniz
    /// sürümün ilk açılışında bir kez çağırarak var olan aboneleri aktarın. `restorePurchases()` ile aynı işi yapar.
    @discardableResult
    public func syncPurchases() async throws -> CustomerInfo {
        try await core.restorePurchases()
    }

    /// Cihazdaki tüm geçerli işlemleri Monaryo'ya gönderir ve güncel `CustomerInfo` değerini döndürür.
    /// Test Store'da (`useTestStore`) bilgiyi sunucudan zorla yeniler.
    ///
    /// - Parameter syncWithAppStore: `true` ise önce `AppStore.sync()` çağrılır. Kullanıcıdan App Store hesabının
    ///   parolası istenebildiği için varsayılan `false`'tur; yalnız kullanıcı "geri yükle" düğmesine bastığında ve
    ///   beklenen satın alma görünmüyorsa açın. Kullanıcı parola ekranını kapatırsa `purchaseCancelled` fırlatılır.
    @discardableResult
    public func restorePurchases(syncWithAppStore: Bool = false) async throws -> CustomerInfo {
        try await core.restorePurchases(syncWithAppStore: syncWithAppStore)
    }

    /// Hazır paywall'daki "geri yükle" düğmesi: sonuç olayı paywall bilgisiyle gönderilir.
    func restorePurchases(context: PurchaseAttemptContext) async throws -> CustomerInfo {
        try await core.restorePurchases(context: context)
    }

    // MARK: - App Store'dan başlatılan satın alma

    /// Ertelenen (`PurchaseIntentDecision.deferPurchase`) App Store satın almasını başlatır, Monaryo'da doğrular ve
    /// tamamlar. App Store'un seçtirdiği win-back teklifi varsa uygulanır.
    ///
    /// - Throws: `purchase(package:)` ile aynı hatalar; gözlemci kipinde `observer_mode_enabled`.
    @discardableResult
    public func purchase(intent: StorePurchaseIntent) async throws -> PurchaseResult {
        try await core.purchase(intent: intent)
    }

    // MARK: - Teklifler (sözleşme 3.8)

    /// Uygulamanın etkin tekliflerini ve geçerli kullanıcının uygunluğunu döndürür (`GET /sdk/v1/offers`).
    ///
    /// - Parameter productID: Verilirse yalnız bu ürünün teklifleri döner.
    public func offers(productID: String? = nil) async throws -> [StoreOffer] {
        try await core.offers(productID: productID)
    }

    /// Paketi bir teklifle satın alır; başarıda işlem Monaryo'da doğrulanır ve ardından tamamlanır.
    ///
    /// - Apple promosyon teklifi: imza `POST /sdk/v1/offers/sign` ile alınır (önbelleğe alınmaz); satın alma aynı
    ///   `appAccountToken` ile yapılır.
    /// - Apple win-back teklifi: StoreKit `.winBackOffer` (iOS 18+ / macOS 15+).
    ///
    /// - Throws: Kullanıcı iptal ederse `purchaseCancelled`; teklif bu yolla kullanılamıyorsa (teklif kodu, Google
    ///   teklifi, Test Store, eski işletim sistemi) `client` hatası `offer_not_supported`; sunucu reddederse
    ///   `offer_not_found` / `offer_not_eligible`.
    @discardableResult
    public func purchase(package: Package, offer: StoreOffer) async throws -> PurchaseResult {
        try await core.purchase(package: package, offer: offer)
    }

    /// Apple teklif kodu kullanım ekranını gösterir. Kod kullanılınca işlem `Transaction.updates` üzerinden
    /// otomatik olarak Monaryo'ya bildirilir.
    ///
    /// - iOS 16+: `AppStore.presentOfferCodeRedeemSheet(in:)`; iOS 15: StoreKit 1 kod kullanım ekranı.
    /// - macOS 15+: `AppStore.presentOfferCodeRedeemSheet(from:)`; macOS 12–14'te desteklenmez.
    ///
    /// - Throws: Etkin pencere bulunamazsa ya da sistem desteklemiyorsa `client` hatası `presentation_unavailable`.
    @MainActor
    public func presentOfferCodeRedeemSheet() async throws {
        try await SystemStoreUI.presentOfferCodeRedeemSheet()
    }

    /// Ürünün cihazdaki son StoreKit işleminin kimliği (Customer Center iade isteği için).
    func latestTransactionID(for productID: String) async -> UInt64? {
        await core.latestTransactionID(for: productID)
    }

    /// Geçerli (genellikle anonim) kimliği verilen kimliğe bağlar.
    @discardableResult
    public func logIn(_ appUserID: String) async throws -> LogInResult {
        try await core.logIn(appUserID)
    }

    /// Yeni bir anonim kimliğe geçer ve onun bilgisini döndürür.
    @discardableResult
    public func logOut() async throws -> CustomerInfo {
        // Değerler önceki kullanıcıya ait olabilir (ör. adı).
        paywallState.variables = [:]
        return try await core.logOut()
    }

    // MARK: - Oyun cüzdanı (sözleşme 3.10)

    /// Geçerli kullanıcının sanal para bakiyelerini sunucudan okur.
    ///
    /// Eski bakiye yanıltıcı olacağından önbelleğe alınmaz ve ağ yoksa hata fırlatılır. Satın almadan sonra bakiyeyi
    /// yenilemek için `purchase` başarıyla dönünce ya da `customerInfoStream` yeni değer verince yeniden çağırın.
    public func wallet() async throws -> Wallet {
        try await core.wallet()
    }

    /// Cüzdan hareketlerini yeniden eskiye sayfalar.
    ///
    /// - Parameters:
    ///   - currency: Verilirse yalnız bu para biriminin hareketleri döner.
    ///   - limit: Sayfa boyutu, 1–200; verilmezse sunucu varsayılanı (50).
    ///   - cursor: Önceki sayfanın `nextCursor` değeri.
    public func walletTransactions(
        currency: String? = nil,
        limit: Int? = nil,
        cursor: String? = nil
    ) async throws -> WalletTransactionPage {
        try await core.walletTransactions(currency: currency, limit: limit, cursor: cursor)
    }

    /// Geçerli kullanıcının cüzdanından harcar.
    ///
    /// `Idempotency-Key` çağrı başına bir kez üretilir ve otomatik yeniden denemelerde aynı kalır. Harcama çevrimdışı
    /// kuyruğa alınmaz, yerel bakiye tahmin edilmez. Sonuç belirsiz kalırsa (`network_error`, 5xx) aynı girdiyi
    /// `MonaryoError.idempotencyKey` ile, kimlik değişmeden yeniden gönderin. `Task` iptalinde `CancellationError`
    /// anahtar taşımaz; iptal edilebilen akışlarda kendi `idempotencyKey` değerinizi verin.
    ///
    /// - Parameters:
    ///   - amount: 1–1.000.000.000.
    ///   - reference: Kendi referansınız (ör. ürün kimliği), en çok 120 karakter.
    ///   - idempotencyKey: 1–200 yazdırılabilir ASCII karakter; verilmezse SDK üretir.
    /// - Throws: `insufficient_balance`, `client_spend_disabled`, `currency_not_found`, `idempotency_key_reused`;
    ///   geçersiz girdide istek gönderilmeden `validation_failed`.
    @discardableResult
    public func spendCurrency(
        _ currency: String,
        amount: Int64,
        reference: String? = nil,
        idempotencyKey: String? = nil
    ) async throws -> WalletOperation {
        try await core.spendCurrency(currency, amount: amount, reference: reference, idempotencyKey: idempotencyKey)
    }

    // MARK: - Öznitelikler (sözleşme bölüm 3.5)

    /// Geçerli kimliğin (anonim olabilir) özniteliklerini yazar. Değeri `nil` olan öznitelik silinir.
    ///
    /// Rezerve olmayan `$` anahtarları (`$ip` dahil), `^[A-Za-z][A-Za-z0-9_.-]{0,39}$` desenine uymayan
    /// anahtarlar, 500 karakteri aşan değerler ve 50'den fazla anahtar istek gönderilmeden reddedilir.
    ///
    /// - Throws: Doğrulama hatasında `MonaryoError.invalidAttributes` (kod `validation_failed`).
    @discardableResult
    public func setAttributes(_ attributes: [String: String?]) async throws -> SetAttributesResult {
        try await core.setAttributes(attributes)
    }

    /// `$email` özniteliğini yazar; `nil` siler.
    @discardableResult
    public func setEmail(_ email: String?) async throws -> SetAttributesResult {
        try await setAttributes([SubscriberAttributeKey.email: email])
    }

    /// `$displayName` özniteliğini yazar; `nil` siler.
    @discardableResult
    public func setDisplayName(_ displayName: String?) async throws -> SetAttributesResult {
        try await setAttributes([SubscriberAttributeKey.displayName: displayName])
    }

    /// `$phoneNumber` özniteliğini yazar (`+` ve 7–15 rakam); `nil` siler.
    @discardableResult
    public func setPhoneNumber(_ phoneNumber: String?) async throws -> SetAttributesResult {
        try await setAttributes([SubscriberAttributeKey.phoneNumber: phoneNumber])
    }

    /// APNs cihaz jetonunu (`$apnsTokens`, onaltılık metin) yazar; `nil` siler.
    @discardableResult
    public func setPushToken(_ token: String?) async throws -> SetAttributesResult {
        try await setAttributes([SubscriberAttributeKey.apnsTokens: token])
    }

    /// `application(_:didRegisterForRemoteNotificationsWithDeviceToken:)` jetonunu onaltılık metne çevirip yazar.
    @discardableResult
    public func setPushToken(_ deviceToken: Data) async throws -> SetAttributesResult {
        try await setPushToken(deviceToken.map { String(format: "%02x", $0) }.joined())
    }

    /// App Tracking Transparency izin durumunu (`$attConsentStatus`) yazar.
    @discardableResult
    public func setAttConsentStatus(_ status: AttConsentStatus) async throws -> SetAttributesResult {
        try await setAttributes([SubscriberAttributeKey.attConsentStatus: status.rawValue])
    }

    /// Reklam kimliğini (IDFA, `$idfa`) yazar; `nil` siler.
    @discardableResult
    public func setAdvertisingId(_ advertisingId: String?) async throws -> SetAttributesResult {
        try await setAttributes([SubscriberAttributeKey.idfa: advertisingId])
    }

    // MARK: - Web satın alması (sözleşme 3.16)

    /// Satın alma bağlantısında kimliksiz ödeyen alıcının hakkını o anki kullanıcıya bağlar.
    ///
    /// - Parameter codeOrURL: Alıcının ödeme sonuç sayfasında gördüğü kod ya da o sayfadaki düğmenin uygulamayı açtığı adres
    ///   (`monaryo_code` parametresini taşır). Büyük küçük harf, boşluk ve tire fark etmez.
    /// - Returns: Satın almayı içeren güncel bilgi. Kod tek kullanımlıktır; aynı kullanıcıyla yeniden çağırmak zararsızdır.
    /// - Throws: Kod yoksa `validation_failed`; sunucudan `redemption_code_invalid`, `redemption_code_expired`,
    ///   `redemption_code_used` ya da `rate_limited`.
    @discardableResult
    public func redeemWebPurchase(_ codeOrURL: String) async throws -> CustomerInfo {
        try await core.redeemWebPurchase(codeOrURL)
    }

    // MARK: - Apple Ads kaynağı (sözleşme 3.15)

    /// AdServices jetonunu alıp Monaryo'ya gönderir; sunucu indirmenin Apple Ads kaydını okuyup abonenin `$appleAds…`
    /// özniteliklerine yazar. SDK bunu kendiliğinden yapmaz: gizlilik bildiriminize uygun bir anda, kullanıcı başına bir kez
    /// çağırın. ATT izni gerekmez.
    ///
    /// Sonuç birkaç saniye ile 24 saat arasında oluşur ve uygulamaya dönmez. Sonucu bilinen kullanıcıda yeniden çağırmak
    /// zararsızdır; Apple'a yeniden sorulmaz.
    ///
    /// - Throws: Jeton alınamazsa `client` hatası `apple_ads_unavailable`; ağ yoksa `network_error`. İkisinde de sonra
    ///   yeniden deneyin.
    @discardableResult
    public func collectAppleAdsAttribution() async throws -> AppleAdsAttributionStatus {
        // AdServices jetonu eşzamanlı üretir; çağıranın iş parçacığı bekletilmez.
        let token = try await Task.detached { [appleAdsToken] in try appleAdsToken() }.value
        return try await core.submitAppleAdsToken(token)
    }
}

/// `Monaryo.shared` örneğini iş parçacığı güvenli biçimde tutar.
private final class SharedInstanceStorage: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Monaryo?

    var instance: Monaryo? {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    /// Yeni örneği yerleştirir ve öncekini döndürür.
    func replace(with instance: Monaryo) -> Monaryo? {
        lock.lock()
        defer { lock.unlock() }
        let previous = current
        current = instance
        return previous
    }
}
