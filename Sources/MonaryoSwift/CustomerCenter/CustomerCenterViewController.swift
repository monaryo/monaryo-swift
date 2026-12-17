#if canImport(UIKit) && !os(watchOS)
import SwiftUI
import UIKit

/// UIKit uygulamaları için `CustomerCenterView` sarmalayıcısı.
///
/// ```swift
/// let controller = CustomerCenterViewController(options: CustomerCenterOptions(supportEmail: "destek@ornek.com"))
/// present(controller, animated: true)
/// ```
///
/// Kapat düğmesine basıldığında denetleyici kendini kapatır.
@MainActor
public final class CustomerCenterViewController: UIHostingController<CustomerCenterView> {
    /// Kök görünüm oluşturulurken henüz `self` olmadığından kapatma isteği bu kutu üzerinden iletilir.
    private final class DismissRelay {
        weak var controller: UIViewController?
    }

    private let relay: DismissRelay

    /// - Parameters:
    ///   - options: Destek iletişimi, dil ve metin seçenekleri.
    ///   - onRestoreCompleted: Geri yükleme tamamlanınca çağrılır.
    ///   - onDismiss: Denetleyici kendini kapattığında çağrılır.
    public init(
        options: CustomerCenterOptions = CustomerCenterOptions(),
        onRestoreCompleted: (@MainActor (CustomerInfo) -> Void)? = nil,
        onDismiss: (@MainActor () -> Void)? = nil
    ) {
        let relay = DismissRelay()
        self.relay = relay
        let rootView = CustomerCenterView(
            options: options,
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

    @available(*, unavailable, message: "CustomerCenterViewController(options:) kullanın.")
    @MainActor required dynamic init?(coder aDecoder: NSCoder) {
        fatalError("CustomerCenterViewController storyboard ile oluşturulamaz; init(options:) kullanın.")
    }
}
#endif
