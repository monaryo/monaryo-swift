import SwiftUI

/// Bir yerleşimin (placement) paywall'unu yükleyip çizer: yüklenirken ilerleme göstergesi, hata olursa açıklama gösterir.
///
/// ```swift
/// .sheet(isPresented: $showPaywall) {
///     PlacementPaywallView(placement: "onboarding")
/// }
/// ```
///
/// Yerleşimin hangi teklifi ve paywall'u göstereceği Monaryo konsolunda belirlenir. Paywall olayları yerleşimle birlikte
/// raporlanır. Ağ yoksa yerleşimin cihazdaki son yanıtı kullanılır.
public struct PlacementPaywallView: View {
    private let placement: String
    private let onPurchaseCompleted: (@MainActor (CustomerInfo) -> Void)?
    private let onRestoreCompleted: (@MainActor (CustomerInfo) -> Void)?
    private let onDismiss: (@MainActor () -> Void)?

    @State private var result: Result<Offering, MonaryoError>?

    /// - Parameter placement: Konsoldaki yerleşim anahtarı (ör. `onboarding`). Öteki parametreler `PaywallView` ile aynıdır.
    public init(
        placement: String,
        onPurchaseCompleted: (@MainActor (CustomerInfo) -> Void)? = nil,
        onRestoreCompleted: (@MainActor (CustomerInfo) -> Void)? = nil,
        onDismiss: (@MainActor () -> Void)? = nil
    ) {
        self.placement = placement
        self.onPurchaseCompleted = onPurchaseCompleted
        self.onRestoreCompleted = onRestoreCompleted
        self.onDismiss = onDismiss
    }

    public var body: some View {
        if let result {
            PaywallView(
                result: result,
                monaryo: .shared,
                onPurchaseCompleted: onPurchaseCompleted,
                onRestoreCompleted: onRestoreCompleted,
                onDismiss: onDismiss
            )
        } else {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .task { result = await Self.load(placement, from: .shared) }
        }
    }

    static func load(_ placement: String, from monaryo: Monaryo) async -> Result<Offering, MonaryoError>? {
        do {
            guard let offering = try await monaryo.offerings(placement: placement).current else {
                return .failure(.paywallUnavailable(reason: "'\(placement)' yerleşiminde geçerli teklif yok."))
            }
            return .success(offering)
        } catch let error as MonaryoError {
            return .failure(error)
        } catch is CancellationError {
            return nil
        } catch {
            return .failure(.store(description: String(describing: error)))
        }
    }
}
