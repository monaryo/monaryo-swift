import Foundation

/// SDK'nın durum tutan çekirdeği. Tüm değişken durum bu aktörde yalıtılır.
actor MonaryoCore {
    private let api: APIClient
    private let store: any StoreKitClient
    private let identity: IdentityStore
    private let cache: CustomerInfoCache
    private let offeringsCache: OfferingsCache
    private let eventQueue: PaywallEventQueue
    private let pendingPurchases: PendingPurchaseStore
    private let rejectedTransactions: RejectedTransactionStore
    /// Sunucuya ulaşılamazken cihazda doğrulanan satın almaların geçici hakları (sözleşme 7.7).
    private let provisional: ProvisionalAccess
    private let deviceContext: DeviceContext
    private let broadcaster: CustomerInfoBroadcaster
    private let now: @Sendable () -> Date
    /// `true` ise gerçek mağaza çağrılmaz; satın almalar Monaryo Test Store'una yazılır (sözleşme 3.9).
    let useTestStore: Bool
    /// `true` ise satın almayı ve işlem bitirmeyi uygulama yapar; SDK işlemleri yalnız bildirir.
    let observerMode: Bool
    /// Satın alma denemesi olayı kuyruğa yazılınca gönderim de başlatılsın mı? Birim testleri kuyruğu kendisi boşaltır.
    private let flushesAttemptEvents: Bool
    private let logger = MonaryoLogger(category: "Monaryo")

    /// Geçerli kullanıcı kimliği.
    private(set) var appUserID: String
    /// Aynı işlemin eşzamanlı iki kez bildirilmesini önler (satın alma + `Transaction.updates`).
    private var inFlight: [String: Task<CustomerInfo, Error>] = [:]
    /// Olay kuyruğunun aynı anda tek bir gönderimle boşaltılmasını sağlar.
    private var isFlushingEvents = false

    /// Geçici hakkı olan işlemlerin arka planda yeniden gönderimi; birim testleri gönderimi kendisi başlatır.
    private let retriesProvisional: Bool
    private var provisionalRetry: Task<Void, Never>?
    private var provisionalRetryCount = 0
    private var lastProvisionalSync: Date?

    /// Geçici haklı işlemin ilk yeniden gönderim aralığı; her denemede iki katına, en çok 15 dakikaya çıkar.
    static let provisionalRetryDelay: TimeInterval = 30
    static let provisionalMaxRetryDelay: TimeInterval = 15 * 60

    /// Tek istekte gönderilebilecek en çok olay (sözleşme 3.6).
    static let maxEventsPerRequest = 50

    init(
        appUserID: String,
        api: APIClient,
        store: any StoreKitClient,
        identity: IdentityStore,
        cache: CustomerInfoCache,
        offeringsCache: OfferingsCache,
        eventQueue: PaywallEventQueue,
        pendingPurchases: PendingPurchaseStore,
        provisional: ProvisionalAccess,
        deviceContext: DeviceContext,
        broadcaster: CustomerInfoBroadcaster,
        now: @escaping @Sendable () -> Date,
        useTestStore: Bool = false,
        observerMode: Bool = false,
        flushesAttemptEvents: Bool = true,
        retriesProvisional: Bool = true
    ) {
        self.appUserID = appUserID
        self.api = api
        self.store = store
        self.identity = identity
        self.cache = cache
        self.offeringsCache = offeringsCache
        self.eventQueue = eventQueue
        self.pendingPurchases = pendingPurchases
        self.rejectedTransactions = RejectedTransactionStore(store: pendingPurchases.store)
        self.provisional = provisional
        self.deviceContext = deviceContext
        self.broadcaster = broadcaster
        self.now = now
        self.useTestStore = useTestStore
        self.observerMode = observerMode
        self.flushesAttemptEvents = flushesAttemptEvents
        self.retriesProvisional = retriesProvisional
    }

    var isAnonymous: Bool {
        IdentityStore.isAnonymous(appUserID)
    }

    // MARK: - CustomerInfo

    /// Önbellek 5 dakikadan tazeyse ağa çıkmadan döner. Değilse sunucudan alınır; ağ ya da sunucu
    /// geçici olarak erişilemezse önbellekteki son değer döner; kayıt üç günden eskiyse süresi dolmuş haklar etkin sayılmaz.
    func customerInfo(forceRefresh: Bool) async throws -> CustomerInfo {
        let userID = appUserID
        if !forceRefresh, let entry = cache.load(for: userID), CustomerInfoCache.isFresh(entry, now: now()) {
            let info = provisional.apply(to: entry.customerInfo, for: userID, now: now())
            broadcaster.publish(info)
            syncProvisionalInBackground()
            return info
        }

        do {
            // Önce bekleyen satın alma gönderilir ki yanıt onu da içersin. Ağ yoksa ikinci istek de bekletmesin.
            if case .network(let error)? = await syncProvisional() { throw MonaryoError.network(error) }
            let info = try await api.getSubscriber(appUserID: userID)
            record(info, for: userID)
            return present(info, for: userID)
        } catch let error as MonaryoError where error.allowsOfflineFallback {
            guard let info = offlineCustomerInfo(for: userID) else { throw error }
            logger.info("CustomerInfo alınamadı (\(error.code)); önbellekteki değer kullanılıyor.")
            if userID == appUserID {
                broadcaster.publish(info)
            }
            return info
        }
    }

    /// Önbellekteki bilgi ve varsa geçici haklar. Sunucuya hiç ulaşılamamışsa yalnız geçici hak varken değer döner.
    private func offlineCustomerInfo(for userID: String) -> CustomerInfo? {
        let date = now()
        let cached = cache.load(for: userID).map { CustomerInfoCache.customerInfo(of: $0, now: date) }
        if let cached { return provisional.apply(to: cached, for: userID, now: date) }
        guard !provisional.activeGrants(for: userID, now: date).isEmpty else { return nil }
        return provisional.apply(to: CustomerInfo(unsyncedAppUserID: userID, at: date), for: userID, now: date)
    }

    /// Sunucunun bilgisine geçerli kullanıcının geçici haklarını ekler.
    private func present(_ info: CustomerInfo, for userID: String) -> CustomerInfo {
        userID == appUserID ? provisional.apply(to: info, for: userID, now: now()) : info
    }

    // MARK: - Offerings

    /// Teklifleri sunucudan alır ve son başarılı yanıtı saklar. Ağ ya da sunucu geçici olarak
    /// erişilemezse aynı kullanıcı için saklanan son yanıt (paywall belgesiyle) kullanılır.
    func offerings(placement: String? = nil) async throws -> Offerings {
        try Validation.validatePlacement(placement)
        let userID = appUserID
        let response: OfferingsResponse
        do {
            let verification: CustomerInfo.VerificationResult
            (response, verification) = try await api.offerings(
                appUserID: userID,
                country: deviceContext.countryCode,
                appVersion: deviceContext.appVersion,
                placement: placement
            )
            // Eşleme uygulamaya aittir; yalnız imzası doğrulanan yanıttan alınır.
            if verification == .verified {
                provisional.saveMap(response.productEntitlements)
            }
            if userID == appUserID {
                offeringsCache.save(response, for: userID, placement: placement, at: now())
            }
            // Ağ erişilebilir: bekleyen paywall olayları da gönderilsin.
            if !eventQueue.load().isEmpty {
                Task { await self.flushEvents() }
            }
            syncProvisionalInBackground()
        } catch let error as MonaryoError where error.allowsOfflineFallback {
            guard let entry = offeringsCache.load(for: userID, placement: placement) else { throw error }
            logger.info("Teklifler alınamadı (\(error.code)); önbellekteki yanıt kullanılıyor.")
            response = entry.response
        }
        return try await makeOfferings(from: response)
    }

    /// Sunucu yanıtını StoreKit ürünleriyle (Test Store'da fiyatsız Test Store ürünleriyle) eşleştirir.
    private func makeOfferings(from response: OfferingsResponse) async throws -> Offerings {
        var productsByID: [String: StoreProduct] = [:]
        if !useTestStore {
            let productIDs = Set(response.offerings.flatMap { offering in
                offering.packages.compactMap { $0.platformProductIds["apple"] }
            })
            let products = try await store.products(for: productIDs)
            productsByID = Dictionary(products.map { ($0.productIdentifier, $0) }, uniquingKeysWith: { first, _ in first })
        }

        var all: [String: Offering] = [:]
        for dto in response.offerings {
            let paywallContext = dto.paywall.map {
                PaywallContext(
                    paywallId: $0.id,
                    paywallVersion: $0.version,
                    experimentId: $0.experimentId,
                    variant: $0.variant,
                    placement: $0.placement
                )
            }
            // Mağazada bulunamayan paketler atlanır (sözleşme bölüm 7).
            let packages = dto.packages.compactMap { package -> Package? in
                if useTestStore {
                    guard let productID = TestStore.productIdentifier(platformProductIds: package.platformProductIds) else {
                        return nil
                    }
                    let product = StoreProduct.testStore(productIdentifier: productID, packageIdentifier: package.identifier)
                    return Package(
                        identifier: package.identifier,
                        offeringIdentifier: dto.identifier,
                        storeProduct: product,
                        webProduct: package.products?.web,
                        paywallContext: paywallContext
                    )
                }
                guard let productID = package.platformProductIds["apple"], let product = productsByID[productID] else {
                    return nil
                }
                return Package(
                    identifier: package.identifier,
                    offeringIdentifier: dto.identifier,
                    storeProduct: product,
                    webProduct: package.products?.web,
                    paywallContext: paywallContext
                )
            }
            let paywall = dto.paywall.map {
                PaywallInfo(
                    id: $0.id,
                    version: $0.version,
                    experimentId: $0.experimentId,
                    variant: $0.variant,
                    placement: $0.placement,
                    rawDocument: $0.document
                )
            }
            all[dto.identifier] = Offering(
                identifier: dto.identifier,
                serverDescription: dto.description ?? "",
                metadata: dto.metadata ?? [:],
                availablePackages: packages,
                paywall: paywall
            )
        }
        let exitOffers = response.offerings.compactMap { dto in dto.paywall?.exitOffer.map { (dto.identifier, $0) } }
        all = PaywallOfferingLinker.link(all, exitOffers: Dictionary(exitOffers, uniquingKeysWith: { _, last in last }))
        let current = response.currentOfferingId.flatMap { all[$0] }
        let experiment = response.experiment.map { OfferingsExperiment(id: $0.id, variant: $0.variant) }
        return Offerings(current: current, all: all, experiment: experiment)
    }

    /// Cihazdaki son `CustomerInfo`; tazeliğine bakılmaz.
    var cachedCustomerInfo: CustomerInfo? {
        offlineCustomerInfo(for: appUserID)
    }

    // MARK: - Sunucusuz satın alma (sözleşme 7.7)

    /// Geçici hakkı olan işlemleri StoreKit'in bitirilmemiş işlem kuyruğundan yeniden gönderir.
    ///
    /// - Returns: Son gönderimin hatası; gönderilecek işlem yoksa ya da hepsi yanıtlandıysa `nil`.
    @discardableResult
    func syncProvisional() async -> MonaryoError? {
        let userID = appUserID
        let grants = provisional.activeGrants(for: userID, now: now())
        guard !grants.isEmpty else { return nil }
        lastProvisionalSync = now()
        let unfinished = await store.unfinishedTransactions()
        var failure: MonaryoError?
        for grant in grants {
            var transaction = unfinished.first { $0.id == grant.transactionId }
            if transaction == nil {
                transaction = await store.transaction(id: grant.transactionId, productID: nil)
            }
            guard let transaction, userID == appUserID else { continue }
            do {
                _ = try await process(transaction, appUserID: userID, report: grant.report)
            } catch {
                logger.info("Geçici haklı işlem bildirilemedi: \(MonaryoLogger.describe(error))")
                failure = error as? MonaryoError
            }
        }
        return failure
    }

    /// Ağın çalıştığı anlaşılınca ya da bilgi okununca çağrılır; en çok 30 saniyede bir gönderir.
    private func syncProvisionalInBackground() {
        guard retriesProvisional, !provisional.activeGrants(for: appUserID, now: now()).isEmpty else { return }
        if let last = lastProvisionalSync, now().timeIntervalSince(last) < Self.provisionalRetryDelay { return }
        Task { await self.syncProvisional() }
    }

    private func scheduleProvisionalRetry() {
        guard retriesProvisional, provisionalRetry == nil,
              !provisional.activeGrants(for: appUserID, now: now()).isEmpty
        else { return }
        let delay = min(Self.provisionalMaxRetryDelay, Self.provisionalRetryDelay * pow(2, Double(min(provisionalRetryCount, 10))))
        provisionalRetry = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await self?.retryProvisional()
        }
    }

    private func retryProvisional() async {
        provisionalRetry = nil
        provisionalRetryCount += 1
        await syncProvisional()
        // Süresi biten geçici hak dinleyicilere de kapanmış görünür.
        if let info = offlineCustomerInfo(for: appUserID) { broadcaster.publish(info) }
        if provisional.activeGrants(for: appUserID, now: now()).isEmpty { provisionalRetryCount = 0 }
        scheduleProvisionalRetry()
    }

    func shutdown() {
        provisionalRetry?.cancel()
        provisionalRetry = nil
    }

    /// Sunucuya ulaşılamadıysa işlem için geçici hak açar; sunucu işlemi reddettiyse açılmış hakkı kapatır.
    private func settleFailure(_ error: any Error, transaction: StoreTransaction, appUserID userID: String, report: PurchaseReport, opensAccess: Bool) {
        guard let error = error as? MonaryoError, !observerMode, !useTestStore else { return }
        let hadGrant = provisional.grant(transactionID: transaction.id, for: userID) != nil
        let isWithdrawn = transaction.verifiedDetails.map { $0.revokedAt != nil || $0.isUpgraded } ?? false
        if error.rejectsTransaction || isWithdrawn {
            provisional.close(transactionID: transaction.id, rejected: error.rejectsTransaction)
            guard hadGrant else { return }
            if let context = pendingPurchases.take(productID: transaction.productID, at: now()) {
                reportAttempt(.purchaseFailed, PurchaseAttempt(appUserID: userID, productID: transaction.productID, context: context), error: error)
            }
        } else if error.allowsProvisionalAccess, opensAccess, userID == appUserID {
            guard provisional.open(transaction, for: userID, report: report, now: now()) else { return }
            if !hadGrant {
                logger.warn("Sunucuya ulaşılamadı; \(transaction.productID) için cihazda doğrulanan satın almayla geçici hak açıldı.")
            }
            scheduleProvisionalRetry()
        } else {
            return
        }
        if userID == appUserID, let info = offlineCustomerInfo(for: userID) { broadcaster.publish(info) }
    }

    // MARK: - Karşılama akışları (sözleşme 3.13)

    func getFlow(_ flowID: String) async throws -> MonaryoFlow {
        try Validation.validateFlowID(flowID)
        return try await api.flow(id: flowID)
    }

    /// Akış olaylarını sırayla kalıcı kuyruğa ekler; göndermez.
    func enqueueFlowEvents(_ drafts: [FlowEventDraft]) {
        for draft in drafts {
            eventQueue.append(PaywallEventPayload(
                id: UUID().uuidString.lowercased(),
                type: draft.type.rawValue,
                appUserId: appUserID,
                occurredAt: MonaryoCoding.formatDate(now()),
                locale: deviceContext.preferredLanguage,
                flowId: draft.flowId,
                flowVersion: draft.flowVersion,
                sessionId: draft.sessionId,
                sequence: draft.sequence,
                screenId: draft.screenId,
                questionId: draft.questionId,
                optionIds: draft.optionIds
            ))
        }
    }

    // MARK: - Müşteri merkezi (sözleşme 3.14)

    /// İptal ve iade akışı ayarı, bu satın alıma ve kullanıcıya göre çözülmüş olarak.
    func customerCenter(target: CustomerCenterTarget, locale: String?, sessionID: String) async throws -> CustomerCenterConfig {
        try await api.customerCenter(
            appUserID: appUserID,
            target: target,
            locale: locale ?? deviceContext.preferredLanguage,
            sessionID: sessionID
        )
    }

    /// Müşteri merkezi olaylarını sırayla kalıcı kuyruğa ekler; göndermez.
    func enqueueCustomerCenterEvents(_ drafts: [CustomerCenterEventDraft]) {
        for draft in drafts {
            eventQueue.append(PaywallEventPayload(
                id: UUID().uuidString.lowercased(),
                type: draft.type,
                appUserId: appUserID,
                occurredAt: MonaryoCoding.formatDate(now()),
                locale: deviceContext.preferredLanguage,
                sessionId: draft.sessionId,
                store: draft.store,
                productId: draft.productId,
                reasonId: draft.reasonId,
                comment: draft.comment,
                offerId: draft.offerId
            ))
        }
    }

    /// Kabul edilen süreli erişimi verir ve güncel abone bilgisini döndürür.
    func claimCustomerCenterAccess(target: CustomerCenterTarget, offerID: String, sessionID: String) async throws -> CustomerInfo {
        try await api.claimCustomerCenterAccess(CustomerCenterAccessRequest(
            appUserId: appUserID,
            sessionId: sessionID,
            offerId: offerID,
            store: target.store,
            productId: target.productID
        ))
        return try await customerInfo(forceRefresh: true)
    }

    /// Müşteri merkezindeki teklifi ya da plan değişikliğini satın alır: `kind` verilmezse ürün teklifsiz alınır; aynı abonelik
    /// grubundaki plan geçişini StoreKit yönetir.
    func purchase(productID: String, offerIdentifier: String? = nil, kind: StoreOffer.Kind? = nil) async throws -> PurchaseResult {
        guard !observerMode else { throw MonaryoError.observerModeActive }
        guard !useTestStore, let product = try await store.products(for: [productID]).first(where: { $0.productIdentifier == productID }) else {
            throw MonaryoError.productNotAvailable(productID: productID)
        }
        let attempt = makeAttempt(productID: productID, context: .none)
        return try await reporting(attempt) {
            if let kind, let offerIdentifier {
                return try await purchaseWithOffer(
                    product: product,
                    offeringID: nil,
                    offer: StoreOffer(store: .apple, kind: kind, productID: productID, offerIdentifier: offerIdentifier),
                    appUserID: attempt.appUserID
                )
            }
            return try await purchaseFromStore(product, appUserID: attempt.appUserID, offeringID: nil, offer: nil, reportsPrice: true)
        }
    }

    // MARK: - Paywall olayları (sözleşme 3.6)

    /// Olayı kalıcı kuyruğa ekler; göndermez.
    func enqueuePaywallEvent(_ draft: PaywallEventDraft) {
        eventQueue.append(makeEventPayload(draft))
    }

    /// Olayı kalıcı kuyruğa ekler ve kuyruğu göndermeyi dener.
    func trackPaywallEvent(_ draft: PaywallEventDraft) async {
        enqueuePaywallEvent(draft)
        await flushEvents()
    }

    /// Taslağa UUID v4 kimlik, geçerli kullanıcı, zaman ve yerel ayar ekler.
    func makeEventPayload(_ draft: PaywallEventDraft) -> PaywallEventPayload {
        PaywallEventPayload(
            id: UUID().uuidString.lowercased(),
            type: draft.type.rawValue,
            appUserId: appUserID,
            occurredAt: MonaryoCoding.formatDate(now()),
            offeringId: draft.offeringId,
            paywallId: draft.paywallId,
            paywallVersion: draft.paywallVersion,
            experimentId: draft.experimentId,
            variant: draft.variant,
            packageId: draft.packageId,
            locale: deviceContext.preferredLanguage,
            // Yalnız sunucudan gelen yerleşim bildirilir: alanı tanımayan eski sunucu olayı reddederdi.
            placement: draft.placement,
            exitOffer: draft.exitOffer ? true : nil
        )
    }

    /// Kuyruktaki olayları en çok 50'lik gruplar halinde gönderir.
    ///
    /// - Başarıda gönderilen olaylar kuyruktan silinir.
    /// - Kalıcı hatada (429 dışındaki 4xx) grup düşürülür; aynı gövde tekrar gönderilse de kabul edilmez.
    /// - Ağ hatası, 5xx ve 429'da olaylar kuyrukta kalır ve sonraki denemede aynı `id` ile gönderilir.
    func flushEvents() async {
        guard !isFlushingEvents else { return }
        isFlushingEvents = true
        defer { isFlushingEvents = false }

        while true {
            let pending = eventQueue.load()
            guard !pending.isEmpty else { return }
            let batch = Array(pending.prefix(Self.maxEventsPerRequest))
            let ids = Set(batch.map(\.id))
            do {
                _ = try await api.postEvents(batch)
                eventQueue.remove(ids: ids)
            } catch let error as MonaryoError {
                if case .server(let server) = error, (400..<500).contains(server.status), server.status != 429 {
                    logger.error("Olaylar kalıcı hatayla reddedildi (\(MonaryoLogger.describe(error))); \(batch.count) olay düşürüldü.")
                    eventQueue.remove(ids: ids)
                    continue
                }
                if case .decoding = error {
                    // Sunucu 2xx döndürdü; olaylar kaydedildi sayılır.
                    eventQueue.remove(ids: ids)
                    continue
                }
                logger.info("Olaylar gönderilemedi (\(error.code)); kuyrukta bekletiliyor.")
                return
            } catch {
                logger.info("Olay gönderimi kesildi: \(MonaryoLogger.describe(error))")
                return
            }
        }
    }

    // MARK: - Satın alma

    func purchase(package: Package) async throws -> PurchaseResult {
        guard !observerMode else { throw MonaryoError.observerModeActive }
        let attempt = makeAttempt(productID: package.storeProduct.productIdentifier, context: PurchaseAttemptContext(package: package))
        return try await reporting(attempt) {
            if useTestStore {
                return try await purchaseInTestStore(package: package, appUserID: attempt.appUserID)
            }
            return try await purchaseFromStore(
                package.storeProduct,
                appUserID: attempt.appUserID,
                offeringID: package.offeringIdentifier,
                offer: nil,
                reportsPrice: true
            )
        }
    }

    /// Paketi bir teklifle satın alır (sözleşme 3.8).
    ///
    /// - Apple `promotional`: önce `POST /sdk/v1/offers/sign`, sonra aynı `appAccountToken` ile StoreKit satın alması.
    /// - Apple `win_back`: StoreKit `.winBackOffer` (iOS 18+ / macOS 15+).
    /// - `offer_code`, Google teklifleri ve Test Store: `offer_not_supported`.
    func purchase(package: Package, offer: StoreOffer) async throws -> PurchaseResult {
        guard !observerMode else { throw MonaryoError.observerModeActive }
        let attempt = makeAttempt(productID: package.storeProduct.productIdentifier, context: PurchaseAttemptContext(package: package))
        return try await reporting(attempt) {
            try await purchaseWithOffer(
                product: package.storeProduct,
                offeringID: package.offeringIdentifier,
                offer: offer,
                appUserID: attempt.appUserID
            )
        }
    }

    /// App Store'dan başlatılan satın almayı (`PurchaseIntent`) tamamlar; paywall dışı satın almadır.
    func purchase(intent: StorePurchaseIntent) async throws -> PurchaseResult {
        guard !observerMode else { throw MonaryoError.observerModeActive }
        let product = intent.storeProduct
        // Test Store'da gerçek mağaza çağrılmaz; App Store ürünü orada satın alınamaz.
        guard !useTestStore else { throw MonaryoError.productNotAvailable(productID: product.productIdentifier) }
        let attempt = makeAttempt(productID: product.productIdentifier, context: .none)
        return try await reporting(attempt) {
            let offer = intent.winBackOfferIdentifier.map { StorePurchaseOptions.Offer.winBack(offerID: $0) }
            return try await purchaseFromStore(
                product,
                appUserID: attempt.appUserID,
                offeringID: nil,
                offer: offer,
                reportsPrice: offer == nil
            )
        }
    }

    private func purchaseWithOffer(
        product: StoreProduct,
        offeringID: String?,
        offer: StoreOffer,
        appUserID userID: String
    ) async throws -> PurchaseResult {
        guard !useTestStore else {
            throw MonaryoError.client(.init(code: .offerNotSupported, message: "Test Store teklifleri desteklemez; teklifsiz purchase(package:) kullanın."))
        }
        guard offer.store == .apple else {
            throw MonaryoError.client(.init(code: .offerNotSupported, message: "'\(offer.store.rawValue)' teklifleri iOS/macOS'ta satın alınamaz."))
        }
        guard offer.productID == product.productIdentifier else {
            throw MonaryoError.client(.init(
                code: .offerNotSupported,
                message: "Teklif '\(offer.productID)' ürününe ait; paket ürünü '\(product.productIdentifier)'."
            ))
        }

        let storeOffer: StorePurchaseOptions.Offer
        switch offer.kind {
        case .promotional:
            // İmza, satın almada StoreKit'e verilen appAccountToken ile aynı değeri içermelidir (sözleşme 3.8.2).
            let signature = try await api.signOffer(SignOfferRequest(
                appUserId: userID,
                productId: offer.productID,
                offerIdentifier: offer.offerIdentifier,
                appAccountToken: AppAccountToken.derive(appUserID: userID).uuidString.lowercased()
            ))
            storeOffer = .promotional(signature)
        case .winBack:
            storeOffer = .winBack(offerID: offer.offerIdentifier)
        case .offerCode:
            throw MonaryoError.client(.init(
                code: .offerNotSupported,
                message: "Teklif kodları satın alınmaz; presentOfferCodeRedeemSheet() ya da redemptionURL kullanın."
            ))
        default:
            throw MonaryoError.client(.init(code: .offerNotSupported, message: "Desteklenmeyen teklif türü: \(offer.kind.rawValue)"))
        }
        return try await purchaseFromStore(
            product,
            appUserID: userID,
            offeringID: offeringID,
            offer: storeOffer,
            reportsPrice: false
        )
    }

    /// Uygulamanın etkin teklifleri ve abonenin uygunluğu (`GET /sdk/v1/offers`).
    func offers(productID: String?) async throws -> [StoreOffer] {
        try await api.offers(appUserID: appUserID, productID: productID)
    }

    /// Ürünün cihazdaki son işleminin kimliği (iade isteği için).
    func latestTransactionID(for productID: String) async -> UInt64? {
        guard !useTestStore else { return nil }
        return await store.latestTransactionID(for: productID)
    }

    /// StoreKit satın alması; başarıda işlem Monaryo'da doğrulanır.
    ///
    /// Her satın alma kullanıcıdan türetilen `appAccountToken` ile yapılır (sözleşme 7.6).
    ///
    /// - Parameter reportsPrice: Teklifli satın almada ödenen tutar ürün fiyatından farklı olduğundan fiyat gönderilmez.
    private func purchaseFromStore(
        _ product: StoreProduct,
        appUserID userID: String,
        offeringID: String?,
        offer: StorePurchaseOptions.Offer?,
        reportsPrice: Bool
    ) async throws -> PurchaseResult {
        let options = StorePurchaseOptions(appAccountToken: AppAccountToken.derive(appUserID: userID), offer: offer)
        let outcome = try await store.purchase(product, options: options)
        switch outcome {
        case .userCancelled:
            throw MonaryoError.purchaseCancelled
        case .pending:
            throw MonaryoError.paymentPending
        case .success(let transaction):
            var report = PurchaseReport(offeringId: offeringID)
            if reportsPrice {
                report.priceMicros = product.priceMicros
                report.currency = product.currencyCode
            }
            let info: CustomerInfo
            do {
                info = try await process(transaction, appUserID: userID, report: report)
            } catch let error as MonaryoError where error.allowsProvisionalAccess {
                // Ödeme alındı ama sunucuya ulaşılamadı: geçici hak açıldıysa satın alma başarılı sayılır, işlem bitirilmez.
                guard let granted = provisionalCustomerInfo(transactionID: transaction.id, for: userID) else { throw error }
                info = granted
            }
            return PurchaseResult(
                customerInfo: info,
                productIdentifier: transaction.productID,
                transactionIdentifier: transaction.id
            )
        }
    }

    private func provisionalCustomerInfo(transactionID: String, for userID: String) -> CustomerInfo? {
        guard userID == appUserID,
              provisional.activeGrants(for: userID, now: now()).contains(where: { $0.transactionId == transactionID })
        else { return nil }
        return offlineCustomerInfo(for: userID)
    }

    /// Test Store satın alması (`POST /sdk/v1/test-store/purchases`, sözleşme 3.9.1).
    private func purchaseInTestStore(package: Package, appUserID userID: String) async throws -> PurchaseResult {
        let productID = package.storeProduct.productIdentifier
        let request = TestStorePurchaseRequest(
            appUserId: userID,
            productId: productID,
            period: TestStore.period(forPackage: package.identifier),
            presentedOfferingId: package.offeringIdentifier
        )
        let response = try await api.postTestStorePurchase(request, idempotencyKey: UUID().uuidString.lowercased())
        record(response.subscriber, for: userID)
        return PurchaseResult(
            customerInfo: response.subscriber,
            productIdentifier: response.transaction?.productId ?? productID,
            transactionIdentifier: response.transaction?.transactionId ?? ""
        )
    }

    /// Cihazdaki tüm geçerli işlemleri tek tek Monaryo'ya bildirir ve son `CustomerInfo` değerini döndürür.
    /// Bir işlem başarısız olsa da diğerleri denenir; sonunda ilk hata fırlatılır.
    ///
    /// - Parameters:
    ///   - syncWithAppStore: `true` ise önce `AppStore.sync()` çağrılır; kullanıcıdan hesap parolası istenebilir.
    ///   - context: Geri yüklemenin başladığı paywall (hazır paywall'daki "geri yükle" düğmesi).
    func restorePurchases(syncWithAppStore: Bool = false, context: PurchaseAttemptContext = .none) async throws -> CustomerInfo {
        let attempt = makeAttempt(productID: nil, context: context)
        do {
            let info = try await performRestore(appUserID: attempt.appUserID, syncWithAppStore: syncWithAppStore)
            reportAttempt(.restoreCompleted, attempt)
            return info
        } catch {
            if !(error is CancellationError) {
                reportAttempt(.restoreFailed, attempt, error: error)
            }
            throw error
        }
    }

    private func performRestore(appUserID userID: String, syncWithAppStore: Bool) async throws -> CustomerInfo {
        // Test Store'da cihazda mağaza işlemi yoktur; bilgi sunucudan zorla yenilenir.
        if useTestStore {
            return try await customerInfo(forceRefresh: true)
        }
        if syncWithAppStore {
            try await store.syncWithAppStore()
        }
        let transactions = await store.currentEntitlements()
        guard !transactions.isEmpty else {
            return try await customerInfo(forceRefresh: true)
        }

        var latest: CustomerInfo?
        var firstError: Error?
        for transaction in transactions {
            try Task.checkCancellation()
            do {
                // Geri yükleme yeni satın alma değildir; sunucuya ulaşılamazsa geçici hak açmaz, hata verir.
                latest = try await process(transaction, appUserID: userID, report: .empty, opensAccess: false)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                logger.error("Geri yüklenen işlem bildirilemedi: \(MonaryoLogger.describe(error))")
                if firstError == nil { firstError = error }
            }
        }
        if let firstError { throw firstError }
        guard let latest else {
            return try await customerInfo(forceRefresh: true)
        }
        return latest
    }

    // MARK: - Satın alma denemesi olayları (sözleşme 3.6.1)

    /// Bir satın alma ya da geri yükleme denemesi; sonucu tek bir olayla bildirilir.
    private struct PurchaseAttempt {
        /// Deneme başladığındaki kullanıcı; arada kimlik değişse de olay ona yazılır.
        let appUserID: String
        /// `restore_*` olaylarında yoktur.
        let productID: String?
        let context: PurchaseAttemptContext
    }

    private func makeAttempt(productID: String?, context: PurchaseAttemptContext) -> PurchaseAttempt {
        PurchaseAttempt(appUserID: appUserID, productID: productID, context: context)
    }

    /// Satın almayı çalıştırır ve sonucunu olay olarak kuyruğa yazar. Olay, satın almanın sonucunu ve uygulamanın
    /// yakaladığı hatayı değiştirmez.
    private func reporting(
        _ attempt: PurchaseAttempt,
        _ operation: () async throws -> PurchaseResult
    ) async throws -> PurchaseResult {
        do {
            let result = try await operation()
            if let productID = attempt.productID,
               provisional.grant(transactionID: result.transactionIdentifier, for: attempt.appUserID) != nil {
                // Satın alma ancak sunucu doğrulayınca tamamlanmış sayılır; olay o zaman bu bağlamla yazılır.
                pendingPurchases.save(productID: productID, context: attempt.context, at: now())
                return result
            }
            if let productID = attempt.productID {
                // Ürünün eski bekleyen kaydı sonraki bir yenilemeyi "tamamlanan bekleyen ödeme" gibi göstermesin.
                pendingPurchases.take(productID: productID, at: now())
            }
            reportAttempt(.purchaseCompleted, attempt)
            return result
        } catch {
            switch error as? MonaryoError {
            case .purchaseCancelled?:
                reportAttempt(.purchaseCancelled, attempt)
            case .paymentPending?:
                if let productID = attempt.productID {
                    pendingPurchases.save(productID: productID, context: attempt.context, at: now())
                }
                reportAttempt(.purchasePending, attempt)
            default:
                // Görev iptalinde mağazadaki sonuç bilinmez; olay üretilmez.
                if !(error is CancellationError) {
                    reportAttempt(.purchaseFailed, attempt, error: error)
                }
            }
            throw error
        }
    }

    /// Deneme sonucunu kalıcı kuyruğa yazar; gönderim beklenmez. Gözlemci kipinde satın almayı uygulama yaptığı için
    /// olay üretilmez.
    private func reportAttempt(_ type: PurchaseAttemptEventType, _ attempt: PurchaseAttempt, error: (any Error)? = nil) {
        guard !observerMode else { return }
        let paywall = attempt.context.paywall
        eventQueue.append(PaywallEventPayload(
            id: UUID().uuidString.lowercased(),
            type: type.rawValue,
            appUserId: attempt.appUserID,
            occurredAt: MonaryoCoding.formatDate(now()),
            offeringId: attempt.context.offeringId,
            paywallId: paywall?.paywallId,
            paywallVersion: paywall?.paywallVersion,
            experimentId: paywall?.experimentId,
            variant: paywall?.variant,
            packageId: attempt.context.packageId,
            locale: deviceContext.preferredLanguage,
            placement: paywall?.placement,
            store: useTestStore ? PurchaseAttemptStore.test : PurchaseAttemptStore.apple,
            productId: attempt.productID,
            errorCode: error.map(PurchaseAttemptErrorCode.make(for:)),
            storeCode: (error as? MonaryoError)?.storeCode
        ))
        if let error {
            logger.debug("\(type.rawValue): \(MonaryoLogger.describe(error))")
        } else {
            logger.debug(type.rawValue)
        }
        if flushesAttemptEvents {
            Task { await self.flushEvents() }
        }
    }

    // MARK: - Gözlemci kipi

    /// Uygulamanın kendi koduyla tamamladığı işlemi bildirir; işlem mağazada bitirilmez.
    func recordPurchase(_ transaction: StoreTransaction, offeringID: String?) async throws -> CustomerInfo {
        try requireObserverMode()
        return try await process(transaction, appUserID: appUserID, report: PurchaseReport(offeringId: offeringID))
    }

    /// İşlemi kimliğiyle cihazdaki StoreKit geçmişinde bulup bildirir.
    func recordPurchase(transactionID: String, productID: String?, offeringID: String?) async throws -> CustomerInfo {
        try requireObserverMode()
        guard let transaction = await store.transaction(id: transactionID, productID: productID) else {
            throw MonaryoError.client(.init(
                code: .transactionNotFound,
                message: "İşlem cihazda bulunamadı: \(transactionID). Tüketilebilir ürünü bildirmeden önce finish() çağırmayın."
            ))
        }
        return try await recordPurchase(transaction, offeringID: offeringID)
    }

    private func requireObserverMode() throws {
        guard !observerMode else { return }
        throw MonaryoError.client(.init(
            code: .observerModeRequired,
            message: "recordPurchase yalnız gözlemci kipinde çağrılır: configure(apiKey:observerMode: true)."
        ))
    }

    /// `Transaction.updates` ya da açılıştaki `Transaction.unfinished` taramasından gelen işlemi (yenileme, aile
    /// paylaşımı, sonradan onaylanan ödeme vb.) bildirir.
    ///
    /// - Returns: Monaryo işlemi kabul ettiyse `true`.
    @discardableResult
    func handleTransactionUpdate(_ transaction: StoreTransaction) async -> Bool {
        let userID = appUserID
        // Sunucunun yakın zamanda kesin olarak reddettiği işlem her açılışta yeniden gönderilmez.
        if rejectedTransactions.contains(transaction.id, at: now()) { return false }
        do {
            _ = try await process(transaction, appUserID: userID, report: .empty)
        } catch {
            if let error = error as? MonaryoError, error.rejectsTransaction {
                rejectedTransactions.add(transaction.id, at: now())
            }
            // İşlem tamamlanmadığı için StoreKit onu bir sonraki açılışta yeniden iletir.
            logger.error("Mağazadan gelen işlem bildirilemedi: \(MonaryoLogger.describe(error))")
            return false
        }
        // Onay bekleyen satın alma sonuçlandı: deneme, başladığı paket ve paywall ile tamamlandı sayılır.
        if !observerMode, let context = pendingPurchases.take(productID: transaction.productID, at: now()) {
            reportAttempt(.purchaseCompleted, PurchaseAttempt(appUserID: userID, productID: transaction.productID, context: context))
        }
        return true
    }

    /// İşlemi `POST /sdk/v1/purchases` ile doğrular; yalnız 200 yanıtından sonra `finish()` çağrılır.
    ///
    /// - Parameter opensAccess: Sunucuya ulaşılamazsa işlem geçici hak açabilir mi (sözleşme 7.7)?
    private func process(
        _ transaction: StoreTransaction,
        appUserID userID: String,
        report: PurchaseReport,
        opensAccess: Bool = true
    ) async throws -> CustomerInfo {
        let grant = provisional.grant(transactionID: transaction.id, for: userID)
        let report = grant?.report ?? report
        if let existing = inFlight[transaction.id] {
            do {
                return present(try await existing.value, for: userID)
            } catch {
                settleFailure(error, transaction: transaction, appUserID: userID, report: report, opensAccess: opensAccess)
                throw error
            }
        }

        let request = ApplePurchaseRequest(
            appUserId: userID,
            signedTransaction: transaction.jwsRepresentation,
            presentedOfferingId: report.offeringId,
            priceMicros: report.priceMicros,
            currency: report.currency
        )
        let api = self.api
        let finishes = !observerMode
        let task = Task<CustomerInfo, Error> {
            let response = try await api.postApplePurchase(request, idempotencyKey: transaction.id)
            // Monaryo işlemi doğrulayıp kaydetti; artık mağazada tamamlanabilir. Gözlemci kipinde bitirmek uygulamanındır.
            if finishes { await transaction.finish() }
            return response.subscriber
        }
        inFlight[transaction.id] = task

        do {
            let info = try await task.value
            inFlight[transaction.id] = nil
            // Sunucu işlemi yanıtladı: geçici hak biter, sonucu sunucunun bilgisi belirler.
            if provisional.close(transactionID: transaction.id),
               let context = pendingPurchases.take(productID: transaction.productID, at: now()) {
                reportAttempt(.purchaseCompleted, PurchaseAttempt(appUserID: userID, productID: transaction.productID, context: context))
            }
            record(info, for: userID)
            return present(info, for: userID)
        } catch {
            inFlight[transaction.id] = nil
            settleFailure(error, transaction: transaction, appUserID: userID, report: report, opensAccess: opensAccess)
            throw error
        }
    }

    // MARK: - Öznitelikler

    /// O anki kimlik (anonim olabilir) için öznitelikleri yazar.
    func setAttributes(_ attributes: [String: String?]) async throws -> SetAttributesResult {
        try Validation.validateAttributes(attributes)
        return try await api.setAttributes(appUserID: appUserID, attributes: attributes)
    }

    /// O anki kimlik için Apple Ads jetonunu gönderir (sözleşme 3.15).
    func submitAppleAdsToken(_ token: String) async throws -> AppleAdsAttributionStatus {
        try await api.postAppleAdsAttribution(appUserID: appUserID, token: token)
    }

    /// Web satın almasını o anki kimliğe bağlar (sözleşme 3.16); yanıt önbelleğe yazılır ve dinleyicilere iletilir.
    func redeemWebPurchase(_ codeOrURL: String) async throws -> CustomerInfo {
        let code = try Validation.webRedemptionCode(in: codeOrURL)
        let userID = appUserID
        let info = try await api.redeemWebPurchase(appUserID: userID, code: code)
        record(info, for: userID)
        return present(info, for: userID)
    }

    // MARK: - Cüzdan

    func wallet() async throws -> Wallet {
        try await api.wallet(appUserID: appUserID)
    }

    func walletTransactions(currency: String?, limit: Int?, cursor: String?) async throws -> WalletTransactionPage {
        try Validation.validateWalletPage(currency: currency, limit: limit, cursor: cursor)
        return try await api.walletTransactions(appUserID: appUserID, currency: currency, limit: limit, cursor: cursor)
    }

    func spendCurrency(_ currency: String, amount: Int64, reference: String?, idempotencyKey: String?) async throws -> WalletOperation {
        let key = idempotencyKey ?? UUID().uuidString.lowercased()
        try Validation.validateSpend(currency: currency, amount: amount, idempotencyKey: key)
        return try await api.spendCurrency(
            appUserID: appUserID,
            body: SpendCurrencyRequest(currency: currency, amount: amount, reference: reference),
            idempotencyKey: key
        )
    }

    // MARK: - Kimlik

    func logIn(_ newAppUserID: String) async throws -> LogInResult {
        try Validation.validateAppUserID(newAppUserID)
        guard !IdentityStore.isAnonymous(newAppUserID) else {
            throw MonaryoError.invalidAppUserID(newAppUserID)
        }
        let oldAppUserID = appUserID
        if oldAppUserID == newAppUserID {
            return LogInResult(customerInfo: try await customerInfo(forceRefresh: false), created: false)
        }

        let response = try await api.identify(appUserID: oldAppUserID, newAppUserID: newAppUserID)
        switchUser(to: newAppUserID, keepsProvisionalAccess: IdentityStore.isAnonymous(oldAppUserID))
        record(response.subscriber, for: newAppUserID)
        syncProvisionalInBackground()
        return LogInResult(customerInfo: present(response.subscriber, for: newAppUserID), created: response.created)
    }

    /// Yeni bir anonim kimlik üretir, önbelleği temizler ve yeni kimliğin bilgisini döndürür.
    func logOut() async throws -> CustomerInfo {
        switchUser(to: IdentityStore.makeAnonymousID())
        return try await customerInfo(forceRefresh: true)
    }

    /// Anonim kullanıcının satın alması giriş yapınca yeni kimliğe geçer; öteki değişimde geçici haklar silinir.
    private func switchUser(to newAppUserID: String, keepsProvisionalAccess: Bool = false) {
        appUserID = newAppUserID
        provisional.switchUser(to: newAppUserID, keepsGrants: keepsProvisionalAccess)
        identity.save(newAppUserID)
        cache.clear()
        offeringsCache.clear()
        broadcaster.reset()
    }

    /// Yanıtı önbelleğe yazar ve dinleyicilere iletir. Bu arada kullanıcı değiştiyse yok sayılır.
    private func record(_ info: CustomerInfo, for userID: String) {
        guard userID == appUserID else { return }
        // Önbellekte yalnız sunucunun bilgisi durur; geçici haklar okunurken eklenir.
        cache.save(info, for: userID, at: now())
        broadcaster.publish(present(info, for: userID))
    }
}
