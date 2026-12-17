import Foundation
import SwiftUI

/// Akışın SDK ile konuştuğu işlemler. Testlerde sahte uygulama verilebilir.
struct FlowActions: Sendable {
    /// Yerleşimin çizilebilir paywall'u; gösterilemiyorsa `nil`.
    let loadPaywall: @Sendable (_ placement: String) async -> Offering?
    /// Olayları kuyruğa yazınca döner; çağrılar sırayla yapılır.
    let track: @Sendable ([FlowEventDraft]) async -> Void

    static func live(_ monaryo: Monaryo) -> FlowActions {
        FlowActions(
            loadPaywall: { placement in
                // Gözlemci kipinde hazır paywall satın alma yapamaz; akış `then` ile sürer.
                guard !monaryo.observerMode,
                      case .success(let offering)? = await PlacementPaywallView.load(placement, from: monaryo),
                      (try? offering.validatePaywall()) != nil
                else { return nil }
                return offering
            },
            track: { drafts in
                await monaryo.enqueueFlowEvents(drafts)
                // Gönderim beklenmez: yavaş ağ, sonraki olayın kuyruğa yazılmasını geciktirmemeli.
                Task { await monaryo.flushPaywallEvents() }
            }
        )
    }
}

/// Akış ekranının durumu: oturumu yürütür, paywall ve izin eylemlerini bekler, sonucu tam bir kez bildirir.
@MainActor
final class FlowViewModel: ObservableObject {
    typealias Completion = @MainActor @Sendable (Result<FlowResult, MonaryoError>) -> Void

    let model: FlowRenderModel
    private(set) var session: FlowSession {
        willSet { objectWillChange.send() }
    }
    /// Akışın üzerinde açık paywall'un teklifi.
    @Published var paywallOffering: Offering?

    private let options: FlowOptions
    private let actions: FlowActions
    private let onEnd: Completion?
    private var openSystemURL: (@MainActor (URL) -> Void)?
    /// Bağlantıyı açan uygulama akışın üzerine tam ekran bir görünüm getirmiş olabilir; bu kaybolma kapanış sayılmaz.
    private var isCoveredByApp = false
    private var hasEnded = false
    /// Son olay yazımı; sonraki olaylar bunu bekler.
    private(set) var lastEventTask: Task<Void, Never>?

    init(
        flow: MonaryoFlow,
        preferredLanguage: String?,
        options: FlowOptions,
        actions: FlowActions,
        onEnd: Completion? = nil
    ) {
        model = FlowRenderModel(document: flow.document, preferredLanguage: preferredLanguage)
        session = FlowSession(flow: flow)
        self.options = options
        self.actions = actions
        self.onEnd = onEnd
    }

    convenience init(flow: MonaryoFlow, monaryo: Monaryo, options: FlowOptions, onEnd: Completion?) {
        self.init(
            flow: flow,
            preferredLanguage: monaryo.preferredLanguage,
            options: options,
            actions: .live(monaryo),
            onEnd: onEnd
        )
    }

    /// Görünüm kapanış bildirilmeden yok edildiyse sonuç yine de iletilir: hiç gösterilemeyen akış hata, gösterilen akış
    /// `dismissed` ile biter.
    deinit {
        guard !hasEnded else { return }
        var session = session
        session.close()
        let drafts = session.drainEvents()
        let result = session.result
        let previous = lastEventTask
        let track = actions.track
        let onEnd = onEnd
        Task { @MainActor in
            if let result {
                onEnd?(.success(result))
            } else {
                onEnd?(.failure(.client(.init(code: .presentationUnavailable, message: "Akış ekranda gösterilemedi."))))
            }
            guard !drafts.isEmpty else { return }
            await previous?.value
            await track(drafts)
        }
    }

    var screen: FlowRenderModel.Screen { model.screens[session.currentIndex] }
    var isFinished: Bool { session.result != nil }

    // MARK: - Yaşam döngüsü

    func handleAppear(openURL: @escaping @MainActor (URL) -> Void) {
        openSystemURL = openURL
        isCoveredByApp = false
        guard !session.isStarted else { return }
        session.start()
        commit()
    }

    /// Görünüm uygulama tarafından kaldırıldı. Akışın üzerini örten paywall ya da uygulama ekranı kapanış değildir.
    func handleDisappear() {
        guard session.pendingAction == nil, !isCoveredByApp else { return }
        close()
    }

    func close() {
        session.close()
        commit()
    }

    // MARK: - Eylemler

    func perform(_ action: FlowAction) {
        run(session.perform(action))
    }

    func select(_ option: FlowOption, in question: FlowChoice) {
        run(session.select(option.id, in: question.id))
    }

    func skip() {
        session.skip()
        commit()
    }

    func systemBack() {
        session.systemBack()
        commit()
    }

    /// Paywall kapandı ya da izin sonucu geldi.
    func resume() {
        session.resume()
        commit()
    }

    private func run(_ effect: FlowSession.Effect) {
        isCoveredByApp = false
        commit()
        switch effect {
        case .none:
            break
        case .openURL(let url):
            if let onOpenURL = options.onOpenURL {
                isCoveredByApp = true
                onOpenURL(url)
            } else {
                openSystemURL?(url)
            }
        case .notifications:
            guard let request = options.onRequestNotifications else {
                resume()
                return
            }
            Task { [weak self] in
                _ = await request()
                self?.resume()
            }
        case .paywall(let placement):
            let load = actions.loadPaywall
            Task { [weak self] in
                let offering = await load(placement)
                self?.showPaywall(offering)
            }
        }
    }

    private func showPaywall(_ offering: Offering?) {
        guard !isFinished, let offering else {
            resume()
            return
        }
        paywallOffering = offering
    }

    /// Biriken olayları kuyruğa yazar; akış bittiyse sonucu bir kez bildirir.
    private func commit() {
        let drafts = session.drainEvents()
        if !drafts.isEmpty {
            let previous = lastEventTask
            let track = actions.track
            lastEventTask = Task {
                await previous?.value
                await track(drafts)
            }
        }
        guard !hasEnded, let result = session.result else { return }
        hasEnded = true
        onEnd?(.success(result))
    }
}
