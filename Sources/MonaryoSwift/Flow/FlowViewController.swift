#if canImport(UIKit) && !os(watchOS)
import SwiftUI
import UIKit

/// UIKit uygulamaları ve köprü kütüphaneleri için `FlowView` sarmalayıcısı (sözleşme 7.4).
///
/// ```swift
/// let flow = try await Monaryo.shared.getFlow("onboarding")
/// present(FlowViewController(flow: flow) { result in
///     if case .success(let value) = result { print(value.status, value.answers) }
/// }, animated: true)
/// ```
///
/// Tam ekran sunulur ve akış bitince kendini kapatır.
@MainActor
public final class FlowViewController: UIHostingController<FlowView> {
    /// Sonucu denetleyici kapandıktan sonra tam bir kez iletir.
    @MainActor
    private final class CompletionRelay {
        weak var controller: UIViewController?
        private var completion: (@MainActor (Result<FlowResult, MonaryoError>) -> Void)?
        private var result: Result<FlowResult, MonaryoError>?

        init(completion: @escaping @MainActor (Result<FlowResult, MonaryoError>) -> Void) {
            self.completion = completion
        }

        func finish(_ result: Result<FlowResult, MonaryoError>) {
            self.result = result
            guard let controller, !controller.isBeingDismissed, let presenter = controller.presentingViewController else {
                deliver()
                return
            }
            presenter.dismiss(animated: true) { self.deliver() }
        }

        func deliver() {
            guard let result, let completion else { return }
            self.completion = nil
            completion(result)
        }
    }

    private let relay: CompletionRelay
    private let viewModel: FlowViewModel

    /// - Parameters:
    ///   - flow: `Monaryo.shared.getFlow(_:)` sonucu.
    ///   - options: Bildirim izni ve bağlantı geri çağrıları.
    ///   - onCompletion: Denetleyici kapandıktan sonra tam bir kez çağrılır. Akış tamamlanırsa, kapatılırsa ya da uygulama
    ///     denetleyiciyi kaldırırsa `.success`; denetleyici hiç gösterilmeden bırakılırsa `presentation_unavailable` kodlu
    ///     `.failure`.
    public convenience init(
        flow: MonaryoFlow,
        options: FlowOptions = FlowOptions(),
        onCompletion: @escaping @MainActor (Result<FlowResult, MonaryoError>) -> Void
    ) {
        self.init(flow: flow, monaryo: .shared, options: options, onCompletion: onCompletion)
    }

    init(
        flow: MonaryoFlow,
        monaryo: Monaryo,
        options: FlowOptions,
        onCompletion: @escaping @MainActor (Result<FlowResult, MonaryoError>) -> Void
    ) {
        let relay = CompletionRelay(completion: onCompletion)
        let viewModel = FlowViewModel(flow: flow, monaryo: monaryo, options: options) { relay.finish($0) }
        self.relay = relay
        self.viewModel = viewModel
        super.init(rootView: FlowView(viewModel: viewModel, monaryo: monaryo))
        relay.controller = self
        modalPresentationStyle = .fullScreen
        isModalInPresentation = !flow.document.closeButton
    }

    @available(*, unavailable, message: "FlowViewController(flow:) kullanın.")
    @MainActor required dynamic init?(coder aDecoder: NSCoder) {
        fatalError("FlowViewController storyboard ile oluşturulamaz; init(flow:) kullanın.")
    }

    public override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        // Üzerine başka bir ekran açıldığında da çağrılır; yalnız gerçekten kaldırılınca akış biter.
        guard isLeaving else { return }
        viewModel.close()
        // Kapanış animasyonunun tamamlanma bloğu çalışmazsa sonuç yine de iletilir.
        Task { [relay] in relay.deliver() }
    }

    private var isLeaving: Bool {
        var controller: UIViewController? = self
        while let current = controller {
            if current.isBeingDismissed || current.isMovingFromParent { return true }
            controller = current.parent
        }
        return false
    }
}
#endif
