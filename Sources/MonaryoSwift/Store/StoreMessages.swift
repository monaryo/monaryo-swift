import Foundation
#if os(iOS) || os(visionOS)
import StoreKit
import UIKit

/// App Store'un uygulama içi iletisinin nedeni (`StoreKit.Message.Reason`).
public struct StoreMessageReason: RawRepresentable, Hashable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    /// Ödeme alınamadı; ileti kullanıcının ödeme yöntemini güncelleyebileceği sayfayı açar (iOS 16.4+).
    public static let billingIssue = StoreMessageReason(rawValue: "billing_issue")
    /// Fiyat artışı onayı.
    public static let priceIncreaseConsent = StoreMessageReason(rawValue: "price_increase_consent")
    /// Win-back teklifi (iOS 18+).
    public static let winBackOffer = StoreMessageReason(rawValue: "win_back_offer")
    /// Genel ya da bu SDK sürümünün tanımadığı ileti.
    public static let generic = StoreMessageReason(rawValue: "generic")
}

/// `StoreKit.Message.messages` akışını dinleyip iletileri uygulamanın istediği ana kadar bekletir.
@available(iOS 16.0, *)
@MainActor
final class StoreMessageCenter {
    static let shared = StoreMessageCenter()

    private var pending: [Message] = []
    private var listener: Task<Void, Never>?

    /// Dinlemeyi başlatır; birden çok çağrı tek dinleyici kurar. Dinleyici varken StoreKit iletileri kendisi göstermez.
    func startDeferring() {
        guard listener == nil else { return }
        listener = Task { [weak self] in
            for await message in Message.messages {
                self?.pending.append(message)
            }
        }
    }

    /// Bekleyen iletilerden nedeni istenenleri sırayla gösterir; ötekiler beklemeyi sürdürür.
    func show(_ reasons: Set<StoreMessageReason>?) throws -> Int {
        let selected = pending.filter { reasons?.contains(Self.reason(of: $0)) ?? true }
        guard !selected.isEmpty else { return 0 }
        guard let scene = SystemStoreUI.activeScene() else {
            throw MonaryoError.client(.init(
                code: .presentationUnavailable,
                message: "App Store iletisi için ön planda etkin bir pencere sahnesi bulunamadı."
            ))
        }
        for message in selected {
            do {
                try message.display(in: scene)
            } catch {
                throw MonaryoError.store(description: String(describing: error))
            }
            pending.removeAll { $0 == message }
        }
        return selected.count
    }

    static func reason(of message: Message) -> StoreMessageReason {
        if message.reason == .priceIncreaseConsent { return .priceIncreaseConsent }
        if #available(iOS 16.4, *), message.reason == .billingIssue { return .billingIssue }
        if #available(iOS 18.0, visionOS 2.0, *), message.reason == .winBackOffer { return .winBackOffer }
        return .generic
    }
}

extension Monaryo {
    /// App Store iletilerini (ör. ödeme sorunu sayfası) kendiliğinden göstermek yerine `showStoreMessages(_:)` çağrılana kadar
    /// bekletir.
    ///
    /// Bu çağrı yapılmazsa bir şey gerekmez: StoreKit iletileri uygulama öne gelince kendisi gösterir. Yalnız iletinin
    /// uygunsuz bir anda (ör. oyun ya da ilk kurulum sırasında) açılmasını önlemek için, uygulama açılırken bir kez çağırın.
    @available(iOS 16.0, *)
    @MainActor
    public static func deferStoreMessages() {
        StoreMessageCenter.shared.startDeferring()
    }

    /// `deferStoreMessages()` ile bekletilen App Store iletilerini gösterir.
    ///
    /// - Parameter reasons: Yalnız bu nedenlerdeki iletiler gösterilir; verilmezse hepsi.
    /// - Returns: Gösterilen ileti sayısı.
    /// - Throws: Ön planda etkin pencere yoksa `client` hatası `presentation_unavailable`.
    @available(iOS 16.0, *)
    @MainActor
    @discardableResult
    public static func showStoreMessages(_ reasons: Set<StoreMessageReason>? = nil) throws -> Int {
        try StoreMessageCenter.shared.show(reasons)
    }
}
#endif
