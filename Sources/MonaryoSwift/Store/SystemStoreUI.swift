import Foundation
import StoreKit
#if canImport(UIKit) && !os(watchOS) && !os(tvOS)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// StoreKit sistem ekranları: teklif kodu kullanımı, abonelik yönetimi ve iade isteği.
/// Etkin pencere sahnesi (iOS) ya da anahtar pencere denetleyicisi (macOS) otomatik bulunur.
@MainActor
enum SystemStoreUI {
    /// Teklif kodu kullanım ekranı.
    static func presentOfferCodeRedeemSheet() async throws {
        #if canImport(UIKit) && !os(watchOS) && !os(tvOS)
        if #available(iOS 16.0, *) {
            let scene = try requireActiveScene()
            do {
                try await AppStore.presentOfferCodeRedeemSheet(in: scene)
            } catch {
                throw MonaryoError.store(description: String(describing: error))
            }
        } else {
            // iOS 15: StoreKit 1 kod kullanım ekranı; işlem Transaction.updates ile gelir.
            SKPaymentQueue.default().presentCodeRedemptionSheet()
        }
        #elseif canImport(AppKit)
        if #available(macOS 15.0, *) {
            guard let controller = keyViewController() else {
                throw unavailable("Teklif kodu ekranı için etkin bir pencere bulunamadı.")
            }
            do {
                try await AppStore.presentOfferCodeRedeemSheet(from: controller)
            } catch {
                throw MonaryoError.store(description: String(describing: error))
            }
        } else {
            throw unavailable("Teklif kodu ekranı macOS 15 ve üstünde kullanılabilir.")
        }
        #else
        throw unavailable("Teklif kodu ekranı bu platformda desteklenmiyor.")
        #endif
    }

    /// App Store abonelik yönetimi ekranı. Gösterilemezse `false` döner (çağıran `managementURL`'e düşer).
    static func showManageSubscriptions() async -> Bool {
        #if canImport(UIKit) && !os(watchOS) && !os(tvOS)
        guard let scene = activeScene() else { return false }
        do {
            try await AppStore.showManageSubscriptions(in: scene)
            return true
        } catch {
            return false
        }
        #else
        // macOS'ta StoreKit abonelik yönetimi ekranı yoktur; managementURL kullanılır.
        return false
        #endif
    }

    /// Ürünün son işlemi için Apple iade isteği ekranı.
    ///
    /// - Returns: Kullanıcı isteği gönderdiyse `true`, vazgeçtiyse `false`.
    static func beginRefundRequest(transactionID: UInt64) async throws -> Bool {
        let status: Transaction.RefundRequestStatus
        #if canImport(UIKit) && !os(watchOS) && !os(tvOS)
        let scene = try requireActiveScene()
        do {
            status = try await Transaction.beginRefundRequest(for: transactionID, in: scene)
        } catch {
            throw MonaryoError.store(description: String(describing: error))
        }
        #elseif canImport(AppKit)
        guard let controller = keyViewController() else {
            throw unavailable("İade isteği için etkin bir pencere bulunamadı.")
        }
        do {
            status = try await Transaction.beginRefundRequest(for: transactionID, in: controller)
        } catch {
            throw MonaryoError.store(description: String(describing: error))
        }
        #else
        throw unavailable("İade isteği bu platformda desteklenmiyor.")
        #endif
        switch status {
        case .success: return true
        case .userCancelled: return false
        @unknown default: return false
        }
    }

    private static func unavailable(_ message: String) -> MonaryoError {
        .client(.init(code: .presentationUnavailable, message: message))
    }

    #if canImport(UIKit) && !os(watchOS) && !os(tvOS)
    /// Ön plandaki etkin pencere sahnesi; yoksa ön plandaki herhangi bir sahne.
    static func activeScene() -> UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first { $0.activationState == .foregroundActive }
            ?? scenes.first { $0.activationState == .foregroundInactive }
    }

    private static func requireActiveScene() throws -> UIWindowScene {
        guard let scene = activeScene() else {
            throw unavailable("Sistem ekranı için ön planda etkin bir pencere sahnesi bulunamadı.")
        }
        return scene
    }
    #elseif canImport(AppKit)
    /// Anahtar (yoksa ana) pencerenin içerik denetleyicisi.
    static func keyViewController() -> NSViewController? {
        let window = NSApplication.shared.keyWindow ?? NSApplication.shared.mainWindow
        return window?.contentViewController
    }
    #endif
}
