#if canImport(UIKit) && !os(watchOS)
import SwiftUI
import UIKit

/// UIKit uygulamaları için `PaywallView` sarmalayıcısı (sözleşme 7.1).
///
/// ```swift
/// let controller = PaywallViewController(offering: offering) { info in
///     print(info.activeEntitlements)
/// }
/// present(controller, animated: true)
/// ```
///
/// Kapatma düğmesine basıldığında ya da (geri çağrı verilmemişse) satın alma tamamlandığında
/// denetleyici kendini kapatır.
@MainActor
public final class PaywallViewController: UIHostingController<PaywallView> {
    /// Kök görünüm oluşturulurken henüz `self` olmadığından kapatma isteği bu kutu üzerinden iletilir.
    private final class DismissRelay {
        weak var controller: UIViewController?
    }

    private let relay: DismissRelay

    /// - Parameters:
    ///   - offering: Paywall'u çizilecek teklif.
    ///   - onPurchaseCompleted: Satın alma doğrulandıktan sonra çağrılır; verilmezse denetleyici kapanır.
    ///   - onRestoreCompleted: Geri yükleme tamamlanınca çağrılır.
    ///   - onDismiss: Denetleyici kendini kapattığında çağrılır.
    public init(
        offering: Offering,
        onPurchaseCompleted: (@MainActor (CustomerInfo) -> Void)? = nil,
        onRestoreCompleted: (@MainActor (CustomerInfo) -> Void)? = nil,
        onDismiss: (@MainActor () -> Void)? = nil
    ) {
        let relay = DismissRelay()
        self.relay = relay
        let rootView = PaywallView(
            offering: offering,
            onPurchaseCompleted: onPurchaseCompleted,
            onRestoreCompleted: onRestoreCompleted,
            onDismiss: {
                if let controller = relay.controller, controller.presentingViewController != nil, !controller.isBeingDismissed {
                    controller.dismiss(animated: true)
                }
                onDismiss?()
            }
        )
        super.init(rootView: rootView)
        relay.controller = self
    }

    @available(*, unavailable, message: "PaywallViewController(offering:) kullanın.")
    @MainActor required dynamic init?(coder aDecoder: NSCoder) {
        fatalError("PaywallViewController storyboard ile oluşturulamaz; init(offering:) kullanın.")
    }
}
#endif
