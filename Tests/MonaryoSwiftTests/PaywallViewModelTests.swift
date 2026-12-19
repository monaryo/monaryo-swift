import Foundation
import Testing
@testable import MonaryoSwift

/// Paywall eylemlerini kaydeden sahte uygulama.
final class PaywallActionRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var recordedDrafts: [PaywallEventDraft] = []
    private var recordedPurchases: [String] = []
    private var nextPurchaseError: Error?
    private var restoreCount = 0

    var drafts: [PaywallEventDraft] { lock.withLock { recordedDrafts } }
    var purchases: [String] { lock.withLock { recordedPurchases } }
    var restores: Int { lock.withLock { restoreCount } }

    func failNextPurchase(with error: Error) {
        lock.withLock { nextPurchaseError = error }
    }

    static func customerInfo(premium: Bool) throws -> CustomerInfo {
        let json = Fixtures.subscriber(appUserID: "user_42", premiumActive: premium)
        return try MonaryoCoding.makeAPIDecoder().decode(SubscriberResponse.self, from: Data(json.utf8)).subscriber
    }

    var actions: PaywallActions {
        PaywallActions(
            purchase: { [self] package in
                let error = lock.withLock { () -> Error? in
                    recordedPurchases.append(package.identifier)
                    defer { nextPurchaseError = nil }
                    return nextPurchaseError
                }
                if let error { throw error }
                return PurchaseResult(
                    customerInfo: try Self.customerInfo(premium: true),
                    productIdentifier: package.storeProduct.productIdentifier,
                    transactionIdentifier: "1000"
                )
            },
            restore: { [self] _ in
                lock.withLock { restoreCount += 1 }
                return try Self.customerInfo(premium: false)
            },
            track: { [self] draft in
                lock.withLock { recordedDrafts.append(draft) }
            }
        )
    }
}

@MainActor
@Suite("Paywall görünüm modeli ve olay akışı")
struct PaywallViewModelTests {
    private func makeViewModel(
        recorder: PaywallActionRecorder,
        products: [StoreProduct] = PaywallFixtures.products
    ) throws -> PaywallViewModel {
        PaywallViewModel(
            offering: try PaywallFixtures.offering(products: products),
            preferredLanguage: "tr-TR",
            store: .inMemory(),
            actions: recorder.actions
        )
    }

    private func drain(_ viewModel: PaywallViewModel) async {
        for task in viewModel.pendingEventTasks { await task.value }
    }

    @Test("Görünme olayı (paywall_impression) bir kez gönderilir")
    func impressionOnce() async throws {
        let recorder = PaywallActionRecorder()
        let viewModel = try makeViewModel(recorder: recorder)
        viewModel.handleAppear()
        viewModel.handleAppear()
        await drain(viewModel)
        #expect(recorder.drafts.map(\.type) == [.impression])
        let draft = try #require(recorder.drafts.first)
        #expect(draft.offeringId == "default")
        #expect(draft.paywallId == "default")
        #expect(draft.paywallVersion == 3)
        #expect(draft.experimentId == "5f0c")
        #expect(draft.variant == "b")
        #expect(draft.packageId == nil)
    }

    @Test("Satın almadan kapatınca paywall_close bir kez gönderilir")
    func closeWithoutPurchase() async throws {
        let recorder = PaywallActionRecorder()
        let viewModel = try makeViewModel(recorder: recorder)
        viewModel.handleAppear()
        viewModel.handleClose()
        viewModel.handleClose()
        await drain(viewModel)
        #expect(recorder.drafts.map(\.type) == [.impression, .close])
    }

    @Test("İlk olayın kaydı yavaşsa bile olaylar kullanıcı sırasıyla kaydedilir")
    func eventsKeepOrderWhenFirstIsSlow() async throws {
        let recorder = PaywallActionRecorder()
        let base = recorder.actions
        let viewModel = PaywallViewModel(
            offering: try PaywallFixtures.offering(products: PaywallFixtures.products),
            preferredLanguage: "tr-TR",
            store: .inMemory(),
            actions: PaywallActions(purchase: base.purchase, restore: base.restore, track: { draft in
                if draft.type == .impression { try? await Task.sleep(nanoseconds: 50_000_000) }
                await base.track(draft)
            })
        )
        viewModel.handleAppear()
        viewModel.handleClose()
        await drain(viewModel)
        #expect(recorder.drafts.map(\.type) == [.impression, .close])
    }

    @Test("CTA purchase_started (packageId ile) gönderir; satın alma sonrası kapanışta paywall_close gönderilmez")
    func purchaseFlow() async throws {
        let recorder = PaywallActionRecorder()
        let viewModel = try makeViewModel(recorder: recorder)
        #expect(viewModel.selectedPackageID == "$annual")
        viewModel.handleAppear()
        viewModel.selectedPackageID = "$monthly"

        let completion = await viewModel.purchase()
        guard case .purchased(let info)? = completion else { Issue.record("Satın alma tamamlanmalıydı"); return }
        #expect(info.isEntitlementActive("premium"))
        #expect(recorder.purchases == ["$monthly"])
        #expect(!viewModel.isBusy)

        viewModel.handleClose()
        await drain(viewModel)
        #expect(recorder.drafts.map(\.type) == [.impression, .purchaseStarted])
        #expect(recorder.drafts.last?.packageId == "$monthly")
    }

    @Test("Kullanıcı iptal ederse hata gösterilmez; kapanışta paywall_close gönderilir")
    func cancelledPurchase() async throws {
        let recorder = PaywallActionRecorder()
        recorder.failNextPurchase(with: MonaryoError.purchaseCancelled)
        let viewModel = try makeViewModel(recorder: recorder)
        viewModel.handleAppear()
        #expect(await viewModel.purchase() == nil)
        #expect(viewModel.errorMessage == nil)
        #expect(!viewModel.isBusy)
        viewModel.handleClose()
        await drain(viewModel)
        #expect(recorder.drafts.map(\.type) == [.impression, .purchaseStarted, .close])
    }

    @Test("Hata iletileri 30 dilde vardır ve hatanın türüne göre seçilir")
    func localizedErrors() {
        for language in SDKLanguage.supported {
            let strings = PaywallStrings.forLocale(language)
            for child in Mirror(reflecting: strings).children {
                #expect((child.value as? String)?.isEmpty == false, "\(language).\(child.label ?? "")")
            }
            #expect(language == "en" || strings.purchaseFailed != PaywallStrings.forLocale("en").purchaseFailed, "\(language)")
        }
        #expect(PaywallStrings.forLocale("pt-BR") == PaywallStrings.forLocale("pt"))
        #expect(PaywallStrings.forLocale("nn-NO") == PaywallStrings.forLocale("nb"))
        #expect(PaywallStrings.forLocale("sw") == PaywallStrings.forLocale("en"))

        let german = PaywallStrings.forLocale("de-DE")
        func message(_ error: MonaryoError) -> String { german.message(for: error, fallback: german.purchaseFailed) }
        #expect(message(.network(URLError(.notConnectedToInternet))) == german.networkError)
        #expect(message(.paymentPending) == german.paymentPending)
        #expect(message(.productNotAvailable(productID: "pro")) == german.productUnavailable)
        #expect(message(.store(description: "x")) == german.purchaseFailed)
    }

    @Test("Çizilemeyen paywall'un iletisi cihaz dilindedir")
    func failureUsesDeviceLanguage() {
        let viewModel = PaywallViewModel(
            error: .paywallUnavailable(reason: "test"),
            preferredLanguage: "fr-FR",
            actions: PaywallActionRecorder().actions
        )
        #expect(viewModel.strings == PaywallStrings.forLocale("fr"))
    }

    @Test("Satın alma hatasında kullanıcıya mesaj gösterilir")
    func purchaseErrorShowsMessage() async throws {
        let recorder = PaywallActionRecorder()
        recorder.failNextPurchase(with: MonaryoError.store(description: "bağlantı kesildi"))
        let viewModel = try makeViewModel(recorder: recorder)
        #expect(await viewModel.purchase() == nil)
        #expect(viewModel.errorMessage == viewModel.strings.purchaseFailed)
        #expect(!viewModel.isBusy)
    }

    @Test("Geri yükleme restorePurchases akışını çağırır")
    func restoreFlow() async throws {
        let recorder = PaywallActionRecorder()
        let viewModel = try makeViewModel(recorder: recorder)
        guard case .restored? = await viewModel.restore() else { Issue.record("Geri yükleme tamamlanmalıydı"); return }
        #expect(recorder.restores == 1)
        #expect(recorder.purchases.isEmpty)
    }

    @Test("Paywall çizilemiyorsa hata durumu oluşur ve olay gönderilmez")
    func failedStateSendsNothing() async throws {
        let recorder = PaywallActionRecorder()
        let viewModel = try makeViewModel(recorder: recorder, products: [])
        guard case .failed(let error) = viewModel.state else { Issue.record("Hata durumu bekleniyordu"); return }
        #expect(error.code == "paywall_unavailable")
        viewModel.handleAppear()
        viewModel.handleClose()
        #expect(await viewModel.purchase() == nil)
        await drain(viewModel)
        #expect(recorder.drafts.isEmpty)
    }
}

extension PaywallViewModel.Completion: Equatable {
    public static func == (lhs: PaywallViewModel.Completion, rhs: PaywallViewModel.Completion) -> Bool {
        switch (lhs, rhs) {
        case (.purchased(let a), .purchased(let b)), (.restored(let a), .restored(let b)):
            return a == b
        default:
            return false
        }
    }
}
