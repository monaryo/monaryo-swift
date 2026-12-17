import Foundation
import SwiftUI

/// Customer Center'ın SDK ve sistemle konuştuğu işlemler. Testlerde sahte uygulama verilebilir.
struct CustomerCenterActions: Sendable {
    let customerInfo: @Sendable (_ forceRefresh: Bool) async throws -> CustomerInfo
    let restore: @Sendable () async throws -> CustomerInfo
    let appUserID: @Sendable () async -> String
    let latestTransactionID: @Sendable (_ productID: String) async -> UInt64?
    /// App Store abonelik yönetimi ekranı; gösterilemezse `false`.
    let showManageSubscriptions: @MainActor @Sendable () async -> Bool
    /// Apple iade isteği ekranı; kullanıcı gönderdiyse `true`.
    let beginRefundRequest: @MainActor @Sendable (_ transactionID: UInt64) async throws -> Bool
    /// İptal ve iade akışının ayarı (sözleşme 3.14.1).
    var centerConfig: @Sendable (_ target: CustomerCenterTarget, _ sessionID: String) async throws -> CustomerCenterConfig = { _, _ in
        throw CancellationError()
    }
    /// Akış olaylarını kalıcı kuyruğa yazar; ağ beklenmez.
    var trackCenterEvents: @Sendable (_ events: [CustomerCenterEventDraft]) async -> Void = { _ in }
    /// Teklifi ya da plan değişikliğini satın alır.
    var purchaseCenterOffer: @Sendable (_ offer: CustomerCenterConfig.Offer) async throws -> Void = { _ in throw CancellationError() }
    /// Süreli erişimi alır ve güncel abone bilgisini döndürür.
    var claimCenterAccess: @Sendable (_ target: CustomerCenterTarget, _ offerID: String, _ sessionID: String) async throws -> CustomerInfo = { _, _, _ in
        throw CancellationError()
    }
    /// Bu cihazda uygulanabilen teklif türleri.
    var supportedOfferTypes: Set<String> = CustomerCenterFlowSession.offerTypes

    static func live(_ monaryo: Monaryo, locale: String? = nil) -> CustomerCenterActions {
        CustomerCenterActions(
            customerInfo: { try await monaryo.customerInfo(forceRefresh: $0) },
            restore: { try await monaryo.restorePurchases() },
            appUserID: { await monaryo.appUserID },
            latestTransactionID: { await monaryo.latestTransactionID(for: $0) },
            showManageSubscriptions: { await SystemStoreUI.showManageSubscriptions() },
            beginRefundRequest: { try await SystemStoreUI.beginRefundRequest(transactionID: $0) },
            centerConfig: { try await monaryo.customerCenter(target: $0, locale: locale, sessionID: $1) },
            trackCenterEvents: { events in
                await monaryo.enqueueCustomerCenterEvents(events)
                Task { await monaryo.flushPaywallEvents() }
            },
            purchaseCenterOffer: { offer in
                let kind: StoreOffer.Kind? = offer.type == "switch_plan" ? nil : StoreOffer.Kind(rawValue: offer.type)
                _ = try await monaryo.purchase(productID: offer.productId ?? "", offerIdentifier: offer.offerIdentifier, kind: kind)
            },
            claimCenterAccess: { try await monaryo.claimCustomerCenterAccess(target: $0, offerID: $1, sessionID: $2) },
            supportedOfferTypes: supportedOfferTypes(canPurchase: !monaryo.observerMode && !monaryo.usesTestStore)
        )
    }

    /// Satın alma yapılamayan kipte (gözlemci, Test Store) ve eski işletim sisteminde uygulanamayacak teklif hiç gösterilmez.
    static func supportedOfferTypes(canPurchase: Bool) -> Set<String> {
        var types = CustomerCenterFlowSession.offerTypes
        if !canPurchase { types.subtract(["promotional", "win_back", "switch_plan"]) }
        if #unavailable(iOS 18.0, macOS 15.0) { types.remove("win_back") }
        return types
    }
}

/// Customer Center ekranının durumu ve kullanıcı eylemleri.
@MainActor
final class CustomerCenterViewModel: ObservableObject {
    enum State: Equatable {
        case loading
        case loaded(CustomerCenterRenderModel)
        case failed(String)
    }

    @Published private(set) var state: State = .loading
    /// Geri yükleme, iade ya da yönetim işlemi sürüyor mu?
    @Published private(set) var isBusy = false
    /// Kullanıcıya gösterilecek sonuç ya da hata iletisi.
    @Published var message: String?
    /// Açık olan iptal ya da iade akışı; yoksa abonelik listesi gösterilir.
    @Published private(set) var flow: CustomerCenterFlowSession?

    let strings: CustomerCenterStrings
    private let options: CustomerCenterOptions
    private let actions: CustomerCenterActions
    private let dateLocale: Locale
    private let timeZone: TimeZone
    private let supportsAppStoreManagement: Bool
    private let centerTimeout: TimeInterval
    private var lastInfo: CustomerInfo?
    private var cancelFlowEnabled = false
    private var support: CustomerCenterConfig.Support?
    /// Ekran açılınca okunan ayar; aynı satın alımda başlatılan ilk akış beklemeden bununla açılır.
    private var prepared: (target: CustomerCenterTarget, sessionID: String, config: CustomerCenterConfig)?

    init(
        options: CustomerCenterOptions,
        preferredLanguage: String?,
        actions: CustomerCenterActions,
        dateLocale: Locale = .current,
        timeZone: TimeZone = .current,
        supportsAppStoreManagement: Bool = CustomerCenterViewModel.platformSupportsAppStoreManagement,
        centerTimeout: TimeInterval = 3
    ) {
        self.centerTimeout = centerTimeout
        self.options = options
        self.actions = actions
        self.dateLocale = dateLocale
        self.timeZone = timeZone
        self.supportsAppStoreManagement = supportsAppStoreManagement
        self.strings = CustomerCenterStrings(
            localeOverride: options.localeOverride,
            preferredLanguage: preferredLanguage,
            overrides: options.strings
        )
    }

    /// App Store abonelik yönetimi ekranı yalnız iOS'ta vardır.
    nonisolated static var platformSupportsAppStoreManagement: Bool {
        #if os(iOS) || os(visionOS)
        return true
        #else
        return false
        #endif
    }

    var model: CustomerCenterRenderModel? {
        if case .loaded(let model) = state { return model }
        return nil
    }

    // MARK: - Yükleme

    /// Abone bilgisini yükler. İlk açılışta önbellek tazeyse ağa çıkılmaz; "Yeniden dene" sunucuya gider.
    func load(forceRefresh: Bool = false) async {
        if model == nil { state = .loading }
        do {
            let info = try await actions.customerInfo(forceRefresh)
            await apply(info)
            await prepareCenter()
        } catch is CancellationError {
            return
        } catch {
            if model == nil {
                state = .failed(Self.describe(error))
            } else {
                message = Self.describe(error)
            }
        }
    }

    private func apply(_ info: CustomerInfo) async {
        let appUserID = await actions.appUserID()
        lastInfo = info
        state = .loaded(CustomerCenterRenderModel(
            customerInfo: info,
            appUserID: appUserID,
            options: options,
            strings: strings,
            dateLocale: dateLocale,
            timeZone: timeZone,
            supportsAppStoreManagement: supportsAppStoreManagement,
            cancelFlowEnabled: cancelFlowEnabled
        ))
    }

    /// İptal akışının ayarını okur. Okunamazsa ya da akış kapalıysa ekran değişmez; kullanıcı aboneliğini "Aboneliği yönet"
    /// ile yönetir.
    private func prepareCenter() async {
        prepared = nil
        guard let info = lastInfo, case .cancelSubscription(let target, _, _)? = model?.cancelAction?.kind else { return }
        let sessionID = UUID().uuidString.lowercased()
        guard let config = await fetchCenter(target: target, sessionID: sessionID) else { return }
        prepared = (target, sessionID, config)
        support = config.support
        if cancelFlowEnabled != (config.cancel != nil) {
            cancelFlowEnabled = config.cancel != nil
            await apply(info)
        }
    }

    /// Ayarı kısa bir süre bekler; gecikme ya da hata kullanıcıyı mağazaya gitmekten alıkoymaz.
    private func fetchCenter(target: CustomerCenterTarget, sessionID: String) async -> CustomerCenterConfig? {
        let fetch = actions.centerConfig
        let nanoseconds = UInt64(centerTimeout * 1_000_000_000)
        return await withTaskGroup(of: CustomerCenterConfig?.self) { group in
            group.addTask { try? await fetch(target, sessionID) }
            group.addTask {
                try? await Task.sleep(nanoseconds: nanoseconds)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    // MARK: - İptal ve iade akışı

    /// Akışı başlatır. Akış kapalıysa, ayar zamanında okunamadıysa ya da gösterilecek bir adım yoksa doğrudan mağazaya geçer.
    ///
    /// - Returns: Açılması gereken adres; mağaza ekranı gösterildiyse ya da akış açıldıysa `nil`.
    func startFlow(_ kind: CustomerCenterFlowKind, target: CustomerCenterTarget) async -> URL? {
        guard !isBusy, flow == nil else { return nil }
        var sessionID = UUID().uuidString.lowercased()
        var config: CustomerCenterConfig?
        if let prepared, prepared.target == target {
            (sessionID, config) = (prepared.sessionID, prepared.config)
        } else {
            isBusy = true
            config = await fetchCenter(target: target, sessionID: sessionID)
            isBusy = false
        }
        prepared = nil
        guard let config, let session = CustomerCenterFlowSession(
            kind: kind,
            target: target,
            sessionID: sessionID,
            config: config,
            supportedOfferTypes: Self.offerTypes(actions.supportedOfferTypes, for: target)
        ) else {
            return await openStore(kind, target: target)
        }
        support = config.support
        return await advance(session)
    }

    /// Satın alma gerektiren teklif yalnız App Store aboneliğinde uygulanabilir.
    private static func offerTypes(_ types: Set<String>, for target: CustomerCenterTarget) -> Set<String> {
        target.store == Store.apple.rawValue ? types : types.subtracting(["promotional", "win_back", "switch_plan"])
    }

    /// Anketteki nedeni gönderir.
    func answerFlow(reasonID: String, comment: String = "") async -> URL? {
        guard !isBusy, var session = flow else { return nil }
        session.answer(reasonID: reasonID, comment: comment)
        return await advance(session)
    }

    /// Anketi ya da teklifi geçip mağazaya gider.
    func skipFlow() async -> URL? {
        guard !isBusy, var session = flow else { return nil }
        session.skip()
        return await advance(session)
    }

    /// Akışı kapatıp abonelik listesine döner.
    func closeFlow() async {
        guard !isBusy, flow != nil else { return }
        flow = nil
        await prepareCenter()
    }

    /// Gösterilen teklifi uygular.
    ///
    /// - Returns: Duraklatma ve destek teklifinde açılması gereken adres.
    func acceptOffer() async -> URL? {
        guard !isBusy, var session = flow, case .offer(let offer) = session.step else { return nil }
        session.accept()
        let events = session.takeEvents()
        flow = session
        await actions.trackCenterEvents(events)
        switch offer.type {
        case "pause":
            flow = nil
            return offer.url.flatMap(URL.init(string:))
        case "support":
            flow = nil
            return await supportURL()
        default:
            break
        }
        isBusy = true
        do {
            if offer.type == "promotional_access" {
                await apply(try await actions.claimCenterAccess(session.target, offer.id, session.sessionID))
                message = strings.string("flow.access.granted")
            } else {
                try await actions.purchaseCenterOffer(offer)
                message = strings.string(offer.type == "switch_plan" ? "flow.plan.changed" : "flow.offer.applied")
            }
            flow = nil
            isBusy = false
            await load(forceRefresh: true)
        } catch {
            isBusy = false
            switch error as? MonaryoError {
            case .purchaseCancelled?: break
            case .paymentPending?:
                flow = nil
                message = strings.string("flow.offer.pending")
            default:
                if !(error is CancellationError) { message = strings.string("flow.offer.failed") }
            }
        }
        return nil
    }

    private func advance(_ next: CustomerCenterFlowSession) async -> URL? {
        var session = next
        let events = session.takeEvents()
        flow = session.step == .store ? nil : session
        await actions.trackCenterEvents(events)
        return session.step == .store ? await openStore(session.kind, target: session.target) : nil
    }

    private func openStore(_ kind: CustomerCenterFlowKind, target: CustomerCenterTarget) async -> URL? {
        switch kind {
        case .refund:
            await requestRefund(productID: target.productID)
            return nil
        case .cancel:
            guard case .cancelSubscription(_, let useSheet, let fallbackURL)? = model?.cancelAction?.kind else { return nil }
            return await manageSubscriptions(useAppStoreSheet: useSheet, fallbackURL: fallbackURL)
        }
    }

    /// Konsoldaki destek adresi; yoksa uygulamanın seçeneklerde verdiği.
    private func supportURL() async -> URL? {
        var merged = options
        if support?.email?.isEmpty == false || support?.url?.isEmpty == false {
            merged.supportEmail = support?.email
            merged.supportURL = support?.url.flatMap(URL.init(string:))
        }
        return CustomerCenterRenderModel.supportURL(options: merged, appUserID: await actions.appUserID(), strings: strings)
    }

    // MARK: - Eylemler

    /// Satın alımları geri yükler ve sonucu iletiyle bildirir.
    ///
    /// - Returns: Başarıda güncel abone bilgisi.
    func restore() async -> CustomerInfo? {
        guard !isBusy else { return nil }
        isBusy = true
        defer { isBusy = false }
        do {
            let info = try await actions.restore()
            await apply(info)
            message = strings.string(info.activeEntitlements.isEmpty ? "restore.none" : "restore.success")
            return info
        } catch is CancellationError {
            return nil
        } catch {
            message = strings.string("restore.failed")
            return nil
        }
    }

    /// Abonelik yönetimi. App Store ekranı gösterilemezse açılması gereken adres döner.
    func manageSubscriptions(useAppStoreSheet: Bool, fallbackURL: URL?) async -> URL? {
        guard !isBusy else { return nil }
        if useAppStoreSheet {
            isBusy = true
            let shown = await actions.showManageSubscriptions()
            isBusy = false
            if shown {
                // Kullanıcı aboneliğini değiştirmiş olabilir; bilgi sunucudan yenilenir.
                await load(forceRefresh: true)
                return nil
            }
        }
        guard let fallbackURL else {
            message = strings.string("manage.failed")
            return nil
        }
        return fallbackURL
    }

    /// Ürünün son App Store işlemi için iade isteği ekranını açar.
    func requestRefund(productID: String) async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        guard let transactionID = await actions.latestTransactionID(productID) else {
            message = strings.string("refund.unavailable")
            return
        }
        do {
            if try await actions.beginRefundRequest(transactionID) {
                message = strings.string("refund.success")
            }
        } catch is CancellationError {
            return
        } catch {
            message = strings.string("refund.failed")
        }
    }

    static func describe(_ error: Error) -> String {
        if let error = error as? LocalizedError, let description = error.errorDescription {
            return description
        }
        return error.localizedDescription
    }
}
