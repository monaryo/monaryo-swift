import SwiftUI

/// Konsolda yayımlanan karşılama akışını yerel SwiftUI bileşenleriyle çizer (sözleşme 7.4).
///
/// ```swift
/// .fullScreenCover(item: $flow) { flow in
///     FlowView(flow: flow) { result in
///         hedef = result.answers["goal"]?.first
///     }
/// }
/// ```
///
/// Akışı `Monaryo.shared.getFlow(_:)` ile indirin ya da indirip tam ekran açmayı `Monaryo.shared.presentFlow(_:options:)`
/// çağrısına bırakın. Akış bitince görünüm kendini kapatır.
public struct FlowView: View {
    @StateObject private var viewModel: FlowViewModel
    private let monaryo: Monaryo
    /// `false` ise kapatmayı ve kaybolmayı görünümü barındıran denetleyici yönetir.
    private let managesDismissal: Bool

    @AccessibilityFocusState private var focusedVisit: Int?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    /// Altta sabit kalabilecek en çok düğme; fazlası içeriğe yer bırakmaz.
    private static let maxPinnedButtons = 4
    private static let maxContentWidth: CGFloat = 600

    /// - Parameters:
    ///   - flow: `Monaryo.shared.getFlow(_:)` sonucu.
    ///   - options: Bildirim izni ve bağlantı geri çağrıları.
    ///   - onFinish: Akış tamamlanınca ya da kapatılınca bir kez çağrılır.
    ///
    /// `Monaryo.configure(apiKey:)` daha önce çağrılmış olmalıdır.
    public init(
        flow: MonaryoFlow,
        options: FlowOptions = FlowOptions(),
        onFinish: (@MainActor (FlowResult) -> Void)? = nil
    ) {
        let monaryo = Monaryo.shared
        self.monaryo = monaryo
        managesDismissal = true
        _viewModel = StateObject(wrappedValue: FlowViewModel(flow: flow, monaryo: monaryo, options: options) { result in
            if case .success(let value) = result { onFinish?(value) }
        })
    }

    /// Kapanışı kendisi yöneten denetleyiciler için.
    init(viewModel: FlowViewModel, monaryo: Monaryo) {
        self.monaryo = monaryo
        managesDismissal = false
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    private var model: FlowRenderModel { viewModel.model }
    private var session: FlowSession { viewModel.session }

    public var body: some View {
        let palette = model.palette(isDark: colorScheme == .dark)
        let screen = viewModel.screen
        // Çok büyük yazıda sabit düğmeler ekranı kaplar; bu durumda içerikle birlikte kayar.
        let pinsFooter = !dynamicTypeSize.isAccessibilitySize && screen.footer.count <= Self.maxPinnedButtons
        ZStack {
            Color(palette.background).ignoresSafeArea()
            VStack(spacing: 0) {
                topBar(palette: palette)
                ScrollView {
                    VStack(spacing: 16) {
                        ForEach(Array(screen.body.enumerated()), id: \.offset) { index, component in
                            if index == screen.focusIndex {
                                componentView(component, palette: palette)
                                    .accessibilityFocused($focusedVisit, equals: session.visit)
                            } else {
                                componentView(component, palette: palette)
                            }
                        }
                        if !pinsFooter { footer(screen.footer, palette: palette) }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 24)
                    .frame(maxWidth: Self.maxContentWidth)
                    .frame(maxWidth: .infinity)
                }
                // Her ziyaret yeni kaydırma alanıdır; ekran değişince içerik en üstten başlar.
                .id(session.visit)
                if pinsFooter, !screen.footer.isEmpty {
                    footer(screen.footer, palette: palette)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 12)
                        .frame(maxWidth: Self.maxContentWidth)
                }
            }
        }
        .environment(\.layoutDirection, model.isRightToLeft ? .rightToLeft : .leftToRight)
        .environment(\.locale, model.locale)
        .accessibilityAction(.escape) { viewModel.systemBack() }
        #if os(macOS)
        .onExitCommand { viewModel.systemBack() }
        #endif
        .interactiveDismissDisabled(!model.document.closeButton)
        .sheet(item: $viewModel.paywallOffering, onDismiss: { viewModel.resume() }) { offering in
            paywall(offering)
        }
        .onAppear { viewModel.handleAppear { openURL($0) } }
        .onDisappear {
            if managesDismissal { viewModel.handleDisappear() }
        }
        .onChange(of: viewModel.isFinished) { isFinished in
            if isFinished, managesDismissal { dismiss() }
        }
        .task(id: session.visit) { await moveAccessibilityFocus(to: session.visit) }
    }

    /// Yeni ekranın başlığı görünüm ağacına girdikten sonra odaklanır.
    private func moveAccessibilityFocus(to visit: Int) async {
        guard visit > 0, (try? await Task.sleep(nanoseconds: 100_000_000)) != nil else { return }
        focusedVisit = visit
    }

    private func paywall(_ offering: Offering) -> some View {
        PaywallView(
            result: .success(offering),
            monaryo: monaryo,
            onPurchaseCompleted: nil,
            onRestoreCompleted: nil,
            onDismiss: nil
        )
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 560)
        #endif
    }

    // MARK: - Üst çubuk

    @ViewBuilder
    private func topBar(palette: PaywallResolvedPalette) -> some View {
        let document = model.document
        let showsBack = document.backButton && session.canGoBack
        let skip = session.screen.skip
        if showsBack || document.progressBar || document.closeButton || skip != nil {
            HStack(spacing: 8) {
                if showsBack {
                    barIcon("chevron.backward", label: model.string("flow.back"), palette: palette) {
                        viewModel.perform(.back)
                    }
                }
                if document.progressBar {
                    progressBar(palette: palette)
                } else {
                    Spacer(minLength: 0)
                }
                if let skip {
                    Button { viewModel.skip() } label: {
                        Text(model.skipText(skip))
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(Color(palette.secondaryText))
                            .lineLimit(2)
                            .padding(.horizontal, 8)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(session.pendingAction != nil)
                    .layoutPriority(1)
                }
                if document.closeButton {
                    barIcon("xmark", label: model.string("flow.close"), palette: palette) { viewModel.close() }
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 4)
            .frame(minHeight: 48)
            // Üst çubuk en büyük yazı boyutlarında içeriğe yer bırakır.
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }
    }

    private func barIcon(
        _ name: String,
        label: String,
        palette: PaywallResolvedPalette,
        action: @escaping @MainActor () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: name)
                .font(.body.weight(.semibold))
                .foregroundColor(Color(palette.secondaryText))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
    }

    private func progressBar(palette: PaywallResolvedPalette) -> some View {
        let progress = model.progress(at: session.currentIndex)
        return GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color(palette.border))
                Capsule()
                    .fill(Color(palette.accent))
                    .frame(width: proxy.size.width * progress)
            }
        }
        .frame(minWidth: 24, maxWidth: .infinity)
        .frame(height: 4)
        .padding(.horizontal, 8)
        .accessibilityRepresentation { ProgressView(value: progress) }
    }

    // MARK: - Bileşenler

    @ViewBuilder
    private func componentView(_ component: FlowComponent, palette: PaywallResolvedPalette) -> some View {
        switch component {
        case .icon(let icon):
            Image(systemName: PaywallRenderModel.symbolName(for: icon))
                .font(.system(size: 56))
                .foregroundColor(Color(palette.accent))
                .frame(maxWidth: .infinity)
                .accessibilityHidden(true)
        case .image(let image):
            FlowImageView(
                image: image,
                label: image.altKey.map { model.string($0) } ?? "",
                placeholder: Color(palette.surface),
                cornerRadius: model.cornerRadius
            )
        case .title(let key):
            centeredText(key, font: .largeTitle.bold(), color: palette.text)
                .accessibilityAddTraits(.isHeader)
        case .subtitle(let key):
            centeredText(key, font: .title3, color: palette.secondaryText)
        case .text(let key):
            centeredText(key, font: .body, color: palette.secondaryText)
        case .features(let items):
            featuresView(items, palette: palette)
        case .spacer(let size):
            Color.clear
                .frame(height: CGFloat(min(max(size, 4), 64)))
                .accessibilityHidden(true)
        case .choice(let choice):
            choiceView(choice, palette: palette)
        case .button(let button):
            buttonView(button, palette: palette)
        }
    }

    private func centeredText(_ key: String, font: Font, color: PaywallColor) -> some View {
        Text(model.string(key))
            .font(font)
            .foregroundColor(Color(color))
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
    }

    private func featuresView(_ items: [FlowFeatureItem], palette: PaywallResolvedPalette) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .top, spacing: 12) {
                    if let icon = item.icon {
                        Image(systemName: PaywallRenderModel.symbolName(for: icon))
                            .font(.title3)
                            .foregroundColor(Color(palette.accent))
                            .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.string(item.titleKey))
                            .font(.headline)
                            .foregroundColor(Color(palette.text))
                        if let bodyKey = item.bodyKey {
                            Text(model.string(bodyKey))
                                .font(.subheadline)
                                .foregroundColor(Color(palette.secondaryText))
                        }
                    }
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Sorular

    private func choiceView(_ choice: FlowChoice, palette: PaywallResolvedPalette) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let titleKey = choice.titleKey {
                Text(model.string(titleKey))
                    .font(.headline)
                    .foregroundColor(Color(palette.text))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(choice.options) { option in
                optionButton(option, in: choice, palette: palette)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func optionButton(_ option: FlowOption, in choice: FlowChoice, palette: PaywallResolvedPalette) -> some View {
        let isSelected = session.isSelected(option.id, in: choice.id)
        let shape = RoundedRectangle(cornerRadius: model.cornerRadius, style: .continuous)
        return Button {
            viewModel.select(option, in: choice)
        } label: {
            HStack(spacing: 12) {
                if let icon = option.icon {
                    Image(systemName: PaywallRenderModel.symbolName(for: icon))
                        .font(.title3)
                        .foregroundColor(Color(palette.accent))
                }
                Text(model.string(option.textKey))
                    .font(.body.weight(.medium))
                    .foregroundColor(Color(palette.text))
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: Self.indicatorName(allowsMultiple: choice.allowsMultiple, isSelected: isSelected))
                    .font(.title3)
                    .foregroundColor(Color(isSelected ? palette.accent : palette.secondaryText))
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .background(Color(palette.surface))
            .clipShape(shape)
            .overlay(shape.stroke(Color(isSelected ? palette.accent : palette.border), lineWidth: isSelected ? 2 : 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .disabled(session.pendingAction != nil)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(model.string(option.textKey)))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : [.isButton])
    }

    /// Tek seçimde radyo düğmesi, çok seçimde onay kutusu.
    private static func indicatorName(allowsMultiple: Bool, isSelected: Bool) -> String {
        if allowsMultiple { return isSelected ? "checkmark.square.fill" : "square" }
        return isSelected ? "largecircle.fill.circle" : "circle"
    }

    // MARK: - Düğmeler

    private func footer(_ buttons: [FlowButton], palette: PaywallResolvedPalette) -> some View {
        VStack(spacing: 10) {
            ForEach(Array(buttons.enumerated()), id: \.offset) { _, button in
                buttonView(button, palette: palette)
            }
        }
    }

    private func buttonView(_ button: FlowButton, palette: PaywallResolvedPalette) -> some View {
        let title = model.string(button.textKey)
        let isRunning = session.pendingAction == button.action
        let isEnabled = session.canPerform(button.action)
        let shape = RoundedRectangle(cornerRadius: model.cornerRadius, style: .continuous)
        let foreground: PaywallColor
        let background: Color
        let border: Color
        switch button.style {
        case .primary: (foreground, background, border) = (palette.onAccent, Color(palette.accent), .clear)
        case .secondary: (foreground, background, border) = (palette.text, Color(palette.surface), Color(palette.border))
        case .link: (foreground, background, border) = (palette.accent, .clear, .clear)
        }
        return Button {
            viewModel.perform(button.action)
        } label: {
            ZStack {
                Text(title)
                    .font(button.style == .link ? .subheadline.weight(.semibold) : .headline)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .opacity(isRunning ? 0 : 1)
                if isRunning {
                    ProgressView()
                        .progressViewStyle(CircularProgressViewStyle(tint: Color(foreground)))
                }
            }
            .foregroundColor(Color(foreground))
            .padding(.horizontal, 16)
            .padding(.vertical, button.style == .link ? 8 : 14)
            .frame(maxWidth: .infinity, minHeight: button.style == .link ? 44 : 52)
            .background(background)
            .clipShape(shape)
            .overlay(shape.stroke(border, lineWidth: 1))
            .contentShape(Rectangle())
            .opacity(isEnabled || isRunning ? 1 : 0.4)
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .accessibilityLabel(Text(title))
    }
}

/// Yalnız https görsel; yüklenemezse yer kaplamadan gizlenir.
private struct FlowImageView: View {
    let image: PaywallImageComponent
    /// Boşsa görsel dekoratiftir; ekran okuyucu atlar.
    let label: String
    let placeholder: Color
    let cornerRadius: Double

    @State private var hasFailed = false

    var body: some View {
        if !hasFailed {
            let view = placeholder
                .aspectRatio(CGFloat(min(max(image.aspectRatio, 0.25), 4)), contentMode: .fit)
                .frame(maxWidth: .infinity)
                .overlay(
                    AsyncImage(url: URL(string: image.url)) { phase in
                        if let loaded = phase.image {
                            if image.fit == .cover {
                                loaded.resizable().scaledToFill()
                            } else {
                                loaded.resizable().scaledToFit()
                            }
                        } else if phase.error != nil {
                            Color.clear.onAppear { hasFailed = true }
                        } else {
                            placeholder
                        }
                    }
                )
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            if label.isEmpty {
                view.accessibilityHidden(true)
            } else {
                view
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(label))
                    .accessibilityAddTraits(.isImage)
            }
        }
    }
}
