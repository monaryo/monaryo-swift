import Foundation
import SwiftUI

/// Paywall'un SDK ile konuştuğu işlemler. Testlerde sahte uygulama verilebilir.
struct PaywallActions: Sendable {
    let purchase: @Sendable (Package) async throws -> PurchaseResult
    /// Sonucun olayı, verilen teklif ve paywall'u ile gönderilir (sözleşme 3.6.1).
    let restore: @Sendable (Offering) async throws -> CustomerInfo
    /// Olayı kuyruğa yazınca döner; çağrılar sırayla yapılır.
    let track: @Sendable (PaywallEventDraft) async -> Void

    /// Verilen Monaryo örneğinin `purchase(package:)`, `restorePurchases()` ve olay kuyruğunu kullanır.
    static func live(_ monaryo: Monaryo) -> PaywallActions {
        PaywallActions(
            purchase: { try await monaryo.purchase(package: $0) },
            restore: { offering in
                try await monaryo.restorePurchases(context: PurchaseAttemptContext(
                    offeringId: offering.identifier,
                    paywall: offering.paywall.map(PaywallContext.init)
                ))
            },
            track: { draft in
                await monaryo.enqueuePaywallEvent(draft)
                // Gönderim beklenmez: yavaş ağ, sonraki olayın kuyruğa yazılmasını geciktirmemeli.
                Task { await monaryo.flushPaywallEvents() }
            }
        )
    }
}

/// Ekrandaki geri sayım. Saniye değişimi yalnız sayacı, bitişi (`PaywallViewModel`) bütün ekranı yeniden çizdirir.
@MainActor
final class PaywallCountdownTimer: ObservableObject {
    @Published private(set) var state: PaywallCountdownState
    private let read: @MainActor () -> PaywallCountdownState
    private var task: Task<Void, Never>?

    init(read: @escaping @MainActor () -> PaywallCountdownState) {
        self.read = read
        state = read()
    }

    func refresh() {
        state = read()
    }

    func start(onEnd: @escaping @MainActor () -> Void) {
        guard task == nil, !state.ended else { return }
        task = Task { [weak self] in
            while let wait = self?.state.nextTick {
                do { try await Task.sleep(nanoseconds: UInt64(max(wait, 0.01) * 1_000_000_000)) } catch { return }
                guard let self else { return }
                refresh()
                if state.ended {
                    onEnd()
                    return
                }
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }
}

/// Paywall ekranının durumu ve kullanıcı eylemleri. Çıkış teklifi aynı ekranda gösterilir (`presentExitOffer()`).
@MainActor
final class PaywallViewModel: ObservableObject {
    enum State {
        case ready(PaywallRenderModel)
        case failed(MonaryoError)
    }

    /// Satın alma ya da geri yüklemenin sonucu.
    enum Completion {
        case purchased(CustomerInfo)
        case restored(CustomerInfo)
    }

    @Published private(set) var state: State
    @Published var selectedPackageID: String?
    /// Gösterilen ekran çıkış teklifi mi?
    @Published private(set) var isExitOffer = false
    /// Belgede geri sayım yoksa `nil`.
    private(set) var countdown: PaywallCountdownTimer?
    /// Satın alma ya da geri yükleme sürüyor mu?
    @Published private(set) var isBusy = false
    /// Kullanıcıya gösterilecek hata mesajı.
    @Published var errorMessage: String?

    private let logger = MonaryoLogger(category: "paywall")
    private let actions: PaywallActions
    private let preferredLanguage: String?
    private let store: PaywallStateStore?
    /// Çizilen belgenin kendi teklifi; geri sayım bitince geçilen teklif `PaywallRenderModel.offering` olur.
    private var offering: Offering?
    private var inputs = PaywallInputs()
    private var impressionSent = false
    private var closeSent = false
    private var purchaseCompleted = false
    /// Gönderilmeyi bekleyen olay görevleri (testlerde beklenebilmesi için tutulur).
    private(set) var pendingEventTasks: [Task<Void, Never>] = []

    init(offering: Offering, preferredLanguage: String?, country: String? = nil, store: PaywallStateStore, actions: PaywallActions) {
        self.actions = actions
        self.preferredLanguage = preferredLanguage
        self.store = store
        self.offering = offering
        inputs.variables = store.variables
        inputs.country = country
        let countdown = Self.makeCountdown(for: offering, store: store)
        self.countdown = countdown
        inputs.countdownEnded = countdown?.state.ended ?? false
        state = Self.makeState(offering: offering, preferredLanguage: preferredLanguage, inputs: inputs)
        selectedPackageID = model?.defaultPackageID
        logFailure()
    }

    /// Gösterilemeyen paywall: hata durumu çizilir.
    init(error: MonaryoError, preferredLanguage: String? = nil, actions: PaywallActions) {
        self.actions = actions
        self.preferredLanguage = preferredLanguage
        store = nil
        state = .failed(error)
        logFailure()
    }

    private static func makeState(offering: Offering, preferredLanguage: String?, inputs: PaywallInputs) -> State {
        do {
            return .ready(try PaywallRenderModel(offering: offering, preferredLanguage: preferredLanguage, inputs: inputs))
        } catch let error as MonaryoError {
            return .failed(error)
        } catch {
            return .failed(.invalidPaywall(reason: String(describing: error)))
        }
    }

    private static func makeCountdown(for offering: Offering, store: PaywallStateStore) -> PaywallCountdownTimer? {
        guard let paywall = offering.paywall, let component = (try? paywall.document())?.countdownComponent else { return nil }
        return PaywallCountdownTimer { store.readCountdown(component, paywallID: paywall.id) }
    }

    var model: PaywallRenderModel? {
        if case .ready(let model) = state { return model }
        return nil
    }

    var selectedOption: PaywallPackageOption? {
        guard let model else { return nil }
        return selectedPackageID.flatMap(model.option(for:)) ?? model.option(for: model.defaultPackageID)
    }

    /// Sekmeyi açar; her sekme kendi varsayılan paketiyle başlar.
    func selectTab(_ id: String) {
        guard !isBusy, model?.selectedTab?.id != id else { return }
        inputs.selectedTabID = id
        selectedPackageID = nil
        rebuild()
    }

    /// Geri sayım ya da sekme değişince modeli yeniler; seçili paket hâlâ gösteriliyorsa korunur.
    private func rebuild() {
        guard let offering else { return }
        inputs.countdownEnded = countdown?.state.ended ?? false
        state = Self.makeState(offering: offering, preferredLanguage: preferredLanguage, inputs: inputs)
        if selectedPackageID.flatMap({ model?.option(for: $0) }) == nil { selectedPackageID = model?.defaultPackageID }
    }

    /// Sayacı cihaz saatine göre tazeler ve işletir; ekran yeniden görünür olduğunda da çağrılır.
    private func startCountdown() {
        guard let countdown, !inputs.countdownEnded else { return }
        countdown.refresh()
        if countdown.state.ended {
            rebuild()
        } else {
            countdown.start { [weak self] in self?.rebuild() }
        }
    }

    // MARK: - Yaşam döngüsü

    /// Paywall ilk kez göründüğünde `paywall_impression` gönderir.
    func handleAppear() {
        startCountdown()
        guard !impressionSent, model != nil else { return }
        impressionSent = true
        send(.impression)
    }

    /// Kullanıcı satın almadan kapattıysa bir kez `paywall_close` gönderir.
    func handleClose() {
        guard !closeSent, !purchaseCompleted, impressionSent else { return }
        closeSent = true
        send(.close)
    }

    /// Ekran kaldırılınca sayaç durur.
    func handleDisappear() {
        countdown?.stop()
        handleClose()
    }

    /// Satın almadan kapatılan paywall'un yerine, tanımlıysa ve sıklık sınırı izin veriyorsa çıkış teklifini getirir.
    ///
    /// - Returns: Çıkış teklifi gösterildiyse `true`; `false` ise ekran kapatılmalıdır.
    func presentExitOffer() -> Bool {
        guard !isExitOffer, !purchaseCompleted, let store, let paywall = offering?.paywall, let exitOffer = paywall.exitOffer,
              store.canShowExitOffer(exitOffer.frequency, paywallID: paywall.id)
        else { return false }
        let countdown = Self.makeCountdown(for: exitOffer.offering, store: store)
        var exitInputs = inputs
        exitInputs.selectedTabID = nil
        exitInputs.countdownEnded = countdown?.state.ended ?? false
        let exitState = Self.makeState(offering: exitOffer.offering, preferredLanguage: preferredLanguage, inputs: exitInputs)
        // İkinci ekran çizilemiyorsa (ör. paketleri mağazada yok) kullanıcı bekletilmez, paywall kapanır.
        guard case .ready(let model) = exitState else { return false }
        store.markExitOfferShown(paywallID: paywall.id)
        self.countdown?.stop()
        self.countdown = countdown
        offering = exitOffer.offering
        inputs = exitInputs
        state = exitState
        selectedPackageID = model.defaultPackageID
        errorMessage = nil
        isExitOffer = true
        impressionSent = false
        closeSent = false
        handleAppear()
        return true
    }

    // MARK: - Eylemler

    /// Seçili paketi satın alır. CTA'ya basılınca `purchase_started` gönderilir. Kullanıcı iptal ederse
    /// sessizce `nil` döner; diğer hatalarda `errorMessage` dolar.
    func purchase() async -> Completion? {
        guard !isBusy, let option = selectedOption else { return nil }
        isBusy = true
        defer { isBusy = false }
        send(.purchaseStarted, packageID: option.id)
        do {
            let result = try await actions.purchase(option.package)
            purchaseCompleted = true
            return .purchased(result.customerInfo)
        } catch MonaryoError.purchaseCancelled {
            return nil
        } catch is CancellationError {
            return nil
        } catch {
            logger.error("Paywall satın alması başarısız: \(MonaryoLogger.describe(error))")
            errorMessage = strings.message(for: error, fallback: strings.purchaseFailed)
            return nil
        }
    }

    /// "Satın alımları geri yükle": `restorePurchases()` çağrılır.
    func restore() async -> Completion? {
        guard !isBusy, let model else { return nil }
        isBusy = true
        defer { isBusy = false }
        do {
            let info = try await actions.restore(model.offering)
            // Etkin hak geri geldiyse paywall satın almayla sonuçlanmış sayılır; kapanışta paywall_close gönderilmez.
            if !info.activeEntitlements.isEmpty { purchaseCompleted = true }
            return .restored(info)
        } catch is CancellationError {
            return nil
        } catch {
            logger.error("Paywall geri yüklemesi başarısız: \(MonaryoLogger.describe(error))")
            errorMessage = strings.message(for: error, fallback: strings.restoreFailed)
            return nil
        }
    }

    // MARK: - Yardımcılar

    private func send(_ type: PaywallEventType, packageID: String? = nil) {
        guard let model else { return }
        let draft = PaywallEventDraft(type: type, offering: model.offering, paywall: model.paywall, packageId: packageID, exitOffer: isExitOffer)
        let track = actions.track
        // Bağımsız görevlerin çalışma sırası garanti değildir; her olay öncekinin kuyruğa yazılmasını bekler.
        let previous = pendingEventTasks.last
        pendingEventTasks.append(Task {
            await previous?.value
            await track(draft)
        })
    }

    /// SDK'nın kendi metinleri: çizilen paywall'un dilinde, paywall çizilemediyse cihaz dilinde.
    var strings: PaywallStrings { model?.sdkStrings ?? .forLocale(preferredLanguage) }

    /// Ekranda yalnız genel bir ileti gösterildiği için çizilemeyen paywall'un nedeni günlüğe yazılır.
    private func logFailure() {
        guard case .failed(let error) = state else { return }
        switch error {
        case .paywallUnavailable(let reason), .invalidPaywall(let reason):
            logger.error("Paywall çizilemedi (\(error.code)): \(reason)")
        default:
            logger.error("Paywall çizilemedi: \(MonaryoLogger.describe(error))")
        }
    }
}
