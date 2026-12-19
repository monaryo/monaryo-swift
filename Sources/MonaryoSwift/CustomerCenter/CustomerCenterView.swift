import SwiftUI

/// Abonenin satın alımlarını gösteren ve yönetmesini sağlayan hazır ekran (Customer Center).
///
/// ```swift
/// .sheet(isPresented: $hesapAcik) {
///     CustomerCenterView(options: CustomerCenterOptions(supportEmail: "destek@ornek.com"))
/// }
/// ```
///
/// - Etkin abonelikleri ve hakları; durumu, yenilenme ya da bitiş tarihini (cihaz yerelinde), mağazayı ve
///   Sandbox/Test rozetini gösterir. Etkin satın alım yoksa boş durum, yüklenirken ilerleme, hata olursa
///   "Yeniden dene" çizilir.
/// - Eylemler: Aboneliği yönet (iOS'ta App Store ekranı, olmazsa `managementURL`), Satın alımları geri yükle,
///   İade iste (Apple aboneliklerinde son işlem için), Destekle iletişime geç (seçeneklerde verilmişse).
/// - Konsolda iptal akışı açıksa "Aboneliği iptal et" eylemi de görünür: neden anketi, nedene uygun teklif ve mağazanın
///   ekranı. Her adımda doğrudan mağazaya geçilebilir. İade isteği de aynı akışla başlayabilir (sözleşme 3.14).
/// - Metinler 30 dildedir (cihaz dili SDK'da yoksa İngilizce), yazı yönü dili izler; açık/koyu tema, Dynamic
///   Type ve VoiceOver desteklenir.
public struct CustomerCenterView: View {
    @StateObject private var viewModel: CustomerCenterViewModel
    private let onRestoreCompleted: (@MainActor (CustomerInfo) -> Void)?
    private let onDismiss: (@MainActor () -> Void)?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.layoutDirection) private var layoutDirection

    /// - Parameters:
    ///   - options: Destek iletişimi, dil ve metin seçenekleri.
    ///   - onRestoreCompleted: Geri yükleme tamamlanınca güncel abone bilgisiyle çağrılır.
    ///   - onDismiss: Kapat düğmesine basılınca çağrılır.
    ///
    /// `Monaryo.configure(apiKey:)` daha önce çağrılmış olmalıdır.
    public init(
        options: CustomerCenterOptions = CustomerCenterOptions(),
        onRestoreCompleted: (@MainActor (CustomerInfo) -> Void)? = nil,
        onDismiss: (@MainActor () -> Void)? = nil
    ) {
        let monaryo = Monaryo.shared
        self.init(
            options: options,
            preferredLanguage: monaryo.preferredLanguage,
            actions: .live(monaryo, locale: options.localeOverride),
            onRestoreCompleted: onRestoreCompleted,
            onDismiss: onDismiss
        )
    }

    init(
        options: CustomerCenterOptions,
        preferredLanguage: String?,
        actions: CustomerCenterActions,
        onRestoreCompleted: (@MainActor (CustomerInfo) -> Void)?,
        onDismiss: (@MainActor () -> Void)?
    ) {
        _viewModel = StateObject(wrappedValue: CustomerCenterViewModel(
            options: options,
            preferredLanguage: preferredLanguage,
            actions: actions
        ))
        self.onRestoreCompleted = onRestoreCompleted
        self.onDismiss = onDismiss
    }

    public var body: some View {
        container
            .environment(\.locale, viewModel.strings.locale)
            .environment(\.layoutDirection, viewModel.strings.isRightToLeft.map { $0 ? .rightToLeft : .leftToRight } ?? layoutDirection)
            .task { await viewModel.load() }
            .alert(Text(viewModel.message ?? ""), isPresented: messageBinding) {
                Button(viewModel.strings.string("action.ok"), role: .cancel) {}
            }
    }

    // MARK: - Kapsayıcı

    @ViewBuilder
    private var container: some View {
        #if os(iOS)
        NavigationView {
            content
                .navigationTitle(viewModel.strings.string("title"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(viewModel.strings.string("action.close")) { close() }
                    }
                }
        }
        .navigationViewStyle(.stack)
        #else
        VStack(spacing: 0) {
            HStack {
                Text(viewModel.strings.string("title"))
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button(viewModel.strings.string("action.close")) { close() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding()
            Divider()
            content
        }
        .frame(minWidth: 380, minHeight: 440)
        #endif
    }

    @ViewBuilder
    private var content: some View {
        if let flow = viewModel.flow {
            CustomerCenterFlowView(viewModel: viewModel, flow: flow) { openURL($0) }
        } else {
            purchases
        }
    }

    @ViewBuilder
    private var purchases: some View {
        switch viewModel.state {
        case .loading:
            loadingView
        case .failed(let message):
            failureView(message)
        case .loaded(let model):
            loadedView(model)
        }
    }

    // MARK: - Durumlar

    private var loadingView: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text(viewModel.strings.string("loading"))
                .font(.body)
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func failureView(_ message: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle")
                .font(.largeTitle)
                .foregroundColor(.secondary)
                .accessibilityHidden(true)
            Text(viewModel.strings.string("error.title"))
                .font(.headline)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            Text(message)
                .font(.body)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
            Button(viewModel.strings.string("error.retry")) {
                Task { await viewModel.load(forceRefresh: true) }
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func loadedView(_ model: CustomerCenterRenderModel) -> some View {
        List {
            if !model.rows.isEmpty {
                Section(header: Text(model.purchasesSectionTitle)) {
                    ForEach(model.rows) { row in
                        rowView(row)
                    }
                }
            }
            if model.showsEmptyState {
                Section {
                    emptyView(model)
                }
            }
            Section(header: Text(model.actionsSectionTitle)) {
                if let notice = model.webManagementNotice {
                    Text(notice)
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }
                ForEach(model.actions) { action in
                    actionButton(action)
                }
            }
        }
        .modifier(CustomerCenterListStyle())
        .disabled(viewModel.isBusy)
        .overlay {
            if viewModel.isBusy {
                ProgressView()
                    .padding(20)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
    }

    private func emptyView(_ model: CustomerCenterRenderModel) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "creditcard")
                .font(.title)
                .foregroundColor(.secondary)
                .accessibilityHidden(true)
            Text(model.emptyTitle)
                .font(.headline)
                .multilineTextAlignment(.center)
            Text(model.emptyMessage)
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }

    private func rowView(_ row: CustomerCenterRenderModel.Row) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(row.title)
                        .font(.headline)
                    Spacer(minLength: 8)
                    Text(row.statusText)
                        .font(.caption.weight(.semibold))
                        .foregroundColor(row.isActive ? .green : .secondary)
                        .multilineTextAlignment(.trailing)
                }
                if let subtitle = row.subtitle {
                    Text(subtitle)
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
                if let dateText = row.dateText {
                    Text(dateText)
                        .font(.subheadline)
                }
                HStack(spacing: 6) {
                    Text(row.storeText)
                        .font(.footnote)
                        .foregroundColor(.secondary)
                    ForEach(row.badges, id: \.self) { badge in
                        Text(badge)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .overlay(Capsule().stroke(Color.secondary, lineWidth: 1))
                            .foregroundColor(.secondary)
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(row.accessibilityLabel))

            if row.showsRefund {
                Button(viewModel.strings.string("action.refund")) {
                    start(.refund, target: CustomerCenterTarget(productID: row.productID, store: Store.apple.rawValue))
                }
                .font(.subheadline)
                .buttonStyle(.borderless)
            }
        }
        .padding(.vertical, 4)
    }

    private func actionButton(_ action: CustomerCenterRenderModel.Action) -> some View {
        Button {
            perform(action)
        } label: {
            Label(action.title, systemImage: Self.symbolName(for: action.kind))
        }
    }

    private static func symbolName(for kind: CustomerCenterRenderModel.Action.Kind) -> String {
        switch kind {
        case .manageSubscriptions: return "gearshape"
        case .cancelSubscription: return "xmark.circle"
        case .restorePurchases: return "arrow.clockwise"
        case .contactSupport: return "envelope"
        }
    }

    // MARK: - Eylemler

    private var messageBinding: Binding<Bool> {
        Binding(
            get: { viewModel.message != nil },
            set: { isPresented in
                if !isPresented { viewModel.message = nil }
            }
        )
    }

    private func perform(_ action: CustomerCenterRenderModel.Action) {
        switch action.kind {
        case .manageSubscriptions(let useAppStoreSheet, let fallbackURL):
            Task {
                if let url = await viewModel.manageSubscriptions(useAppStoreSheet: useAppStoreSheet, fallbackURL: fallbackURL) {
                    openURL(url)
                }
            }
        case .cancelSubscription(let target, _, _):
            start(.cancel, target: target)
        case .restorePurchases:
            Task {
                if let info = await viewModel.restore() {
                    onRestoreCompleted?(info)
                }
            }
        case .contactSupport(let url):
            openURL(url)
        }
    }

    private func start(_ kind: CustomerCenterFlowKind, target: CustomerCenterTarget) {
        Task {
            if let url = await viewModel.startFlow(kind, target: target) {
                openURL(url)
            }
        }
    }

    private func close() {
        onDismiss?()
        dismiss()
    }
}

/// Platforma uygun liste stili: iOS'ta gruplu, macOS'ta iç boşluklu.
private struct CustomerCenterListStyle: ViewModifier {
    func body(content: Content) -> some View {
        #if os(iOS)
        content.listStyle(.insetGrouped)
        #else
        content.listStyle(.inset)
        #endif
    }
}
