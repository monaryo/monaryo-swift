import SwiftUI
#if canImport(UIKit) && !os(watchOS) && !os(tvOS)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Akışı en üstteki ekranın üzerinde açar ve kapanınca sonucu döndürür.
@MainActor
enum FlowPresenter {
    static func present(_ flow: MonaryoFlow, monaryo: Monaryo, options: FlowOptions) async throws -> FlowResult {
        #if canImport(UIKit) && !os(watchOS) && !os(tvOS)
        guard let presenter = topViewController() else {
            throw unavailable("Akış için ön planda etkin bir pencere bulunamadı.")
        }
        return try await withCheckedThrowingContinuation { continuation in
            let controller = FlowViewController(flow: flow, monaryo: monaryo, options: options) { result in
                continuation.resume(with: result)
            }
            presenter.present(controller, animated: true)
        }
        #elseif canImport(AppKit)
        guard let presenter = SystemStoreUI.keyViewController() else {
            throw unavailable("Akış için etkin bir pencere bulunamadı.")
        }
        return try await withCheckedThrowingContinuation { continuation in
            let sheet = SheetReference()
            let viewModel = FlowViewModel(flow: flow, monaryo: monaryo, options: options) { result in
                if let controller = sheet.controller { controller.presentingViewController?.dismiss(controller) }
                continuation.resume(with: result)
            }
            let controller = NSHostingController(
                rootView: FlowView(viewModel: viewModel, monaryo: monaryo).frame(minWidth: 480, minHeight: 640)
            )
            sheet.controller = controller
            presenter.presentAsSheet(controller)
        }
        #else
        throw unavailable("Akış bu platformda gösterilemiyor.")
        #endif
    }

    private static func unavailable(_ message: String) -> MonaryoError {
        .client(.init(code: .presentationUnavailable, message: message))
    }

    #if canImport(UIKit) && !os(watchOS) && !os(tvOS)
    /// Etkin sahnenin anahtar penceresinde en üstte sunulan denetleyici.
    private static func topViewController() -> UIViewController? {
        guard let scene = SystemStoreUI.activeScene() else { return nil }
        var top = (scene.keyWindow ?? scene.windows.first { !$0.isHidden })?.rootViewController
        while let presented = top?.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        return top
    }
    #elseif canImport(AppKit)
    /// Sonuç kapanışı, sayfa denetleyicisi oluşturulmadan önce kurulduğundan denetleyiciye bu kutu üzerinden ulaşılır.
    private final class SheetReference {
        weak var controller: NSViewController?
    }
    #endif
}
