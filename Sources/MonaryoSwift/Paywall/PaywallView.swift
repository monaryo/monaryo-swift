import SwiftUI

/// Monaryo konsolunda tasarlanan paywall'u yerel SwiftUI bileşenleriyle çizer (sözleşme 7.1).
///
/// ```swift
/// let offerings = try await Monaryo.shared.offerings()
/// if let offering = offerings.current, offering.paywall != nil {
///     PaywallView(offering: offering) { info in
///         isPremium = info.isEntitlementActive("premium")
///     }
/// }
/// ```
///
/// - CTA `purchase(package:)`, "Satın alımları geri yükle" `restorePurchases()` akışını çağırır.
/// - Görününce `paywall_impression`, satın almadan kapatılınca `paywall_close`, CTA'da `purchase_started`
///   olayı gönderilir.
/// - Paywall'a konsolda çıkış teklifi tanımlandıysa kullanıcı kapatma düğmesiyle satın almadan çıkınca paywall yerinde o ekranla
///   değişir; `onDismiss` ikinci ekran kapatılınca çağrılır. Sayfayı aşağı kaydırarak kapatmak çıkış teklifini göstermez.
/// - Teklifte paywall yoksa, şema desteklenmiyorsa ya da mağazada hiç paket yoksa hata durumu çizilir;
///   göstermeden önce `Offering.validatePaywall()` ile kontrol edebilirsiniz.
public struct PaywallView: View {
    @StateObject private var viewModel: PaywallViewModel
    private let onPurchaseCompleted: (@MainActor (CustomerInfo) -> Void)?
    private let onRestoreCompleted: (@MainActor (CustomerInfo) -> Void)?
    private let onDismiss: (@MainActor () -> Void)?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    /// - Parameters:
    ///   - offering: Paywall'u çizilecek teklif (`Monaryo.shared.offerings()` sonucundan).
    ///   - onPurchaseCompleted: Satın alma Monaryo'da doğrulandıktan sonra çağrılır. Verilmezse paywall
    ///     satın almadan sonra kendini kapatır.
    ///   - onRestoreCompleted: Geri yükleme tamamlanınca çağrılır.
    ///   - onDismiss: Paywall kendini kapattığında (kapatma düğmesi ya da satın alma sonrası) çağrılır.
    ///
    /// `Monaryo.configure(apiKey:)` daha önce çağrılmış olmalıdır.
    public init(
        offering: Offering,
        onPurchaseCompleted: (@MainActor (CustomerInfo) -> Void)? = nil,
        onRestoreCompleted: (@MainActor (CustomerInfo) -> Void)? = nil,
        onDismiss: (@MainActor () -> Void)? = nil
    ) {
        self.init(
            result: .success(offering),
            monaryo: .shared,
            onPurchaseCompleted: onPurchaseCompleted,
            onRestoreCompleted: onRestoreCompleted,
            onDismiss: onDismiss
        )
    }

    /// Yüklenmiş teklifi ya da yükleme hatasını çizer. Gözlemci kipinde CTA çalışamayacağından hata durumu gösterilir.
    init(
        result: Result<Offering, MonaryoError>,
        monaryo: Monaryo,
        onPurchaseCompleted: (@MainActor (CustomerInfo) -> Void)?,
        onRestoreCompleted: (@MainActor (CustomerInfo) -> Void)?,
        onDismiss: (@MainActor () -> Void)?
    ) {
        _viewModel = StateObject(wrappedValue: {
            let actions = PaywallActions.live(monaryo)
            switch result {
            case .success where monaryo.observerMode:
                return PaywallViewModel(error: .observerModeActive, preferredLanguage: monaryo.preferredLanguage, actions: actions)
            case .success(let offering):
                return PaywallViewModel(
                    offering: offering,
                    preferredLanguage: monaryo.preferredLanguage,
                    country: monaryo.paywallCountry,
                    store: monaryo.paywallState,
                    actions: actions
                )
            case .failure(let error):
                return PaywallViewModel(error: error, preferredLanguage: monaryo.preferredLanguage, actions: actions)
            }
        }())
        self.onPurchaseCompleted = onPurchaseCompleted
        self.onRestoreCompleted = onRestoreCompleted
        self.onDismiss = onDismiss
    }

    public var body: some View {
        switch viewModel.state {
        case .ready(let model):
            content(model)
        case .failed(let error):
            failure(error)
        }
    }

    // MARK: - İçerik

    private func content(_ model: PaywallRenderModel) -> some View {
        let palette = model.palette(isDark: colorScheme == .dark)
        // Çıkış teklifi kullanıcıyı ekranda tutamaz: düğme belgede kapalı olsa da gösterilir.
        let showsCloseButton = viewModel.isExitOffer || model.document.closeButton
        return ZStack(alignment: .topTrailing) {
            Color(palette.background).ignoresSafeArea()
            ScrollView {
                VStack(spacing: 16) {
                    ForEach(Array(model.components.enumerated()), id: \.offset) { index, component in
                        if model.isVisible(at: index, packageID: viewModel.selectedPackageID) {
                            componentView(component, model: model, palette: palette)
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, showsCloseButton ? 48 : 24)
                .padding(.bottom, 24)
            }
            // Çıkış teklifi baştan başlar: kaydırma konumu, karusel sayfası ve video taşınmaz.
            .id(viewModel.isExitOffer)
            if showsCloseButton {
                closeButton(label: model.string("close"), palette: palette)
            }
        }
        .environment(\.layoutDirection, model.isRightToLeft ? .rightToLeft : .leftToRight)
        .environment(\.locale, model.locale)
        .onAppear { viewModel.handleAppear() }
        .onDisappear { viewModel.handleDisappear() }
        .alert(Text(viewModel.errorMessage ?? ""), isPresented: errorBinding) {
            Button(model.string("close"), role: .cancel) {}
        }
    }

    @ViewBuilder
    private func componentView(_ component: PaywallComponent, model: PaywallRenderModel, palette: PaywallResolvedPalette) -> some View {
        let selected = viewModel.selectedPackageID
        switch component {
        case .image(let image):
            imageView(image, model: model, palette: palette)
        case .title(let key):
            Text(model.text(key, packageID: selected))
                .font(.largeTitle.bold())
                .foregroundColor(Color(palette.text))
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .accessibilityAddTraits(.isHeader)
        case .subtitle(let key):
            Text(model.text(key, packageID: selected))
                .font(.title3)
                .foregroundColor(Color(palette.secondaryText))
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        case .text(let key):
            Text(model.text(key, packageID: selected))
                .font(.body)
                .foregroundColor(Color(palette.secondaryText))
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        case .features(let items):
            featuresView(items, model: model, palette: palette)
        case .packages:
            packagesView(model: model, palette: palette)
        case .cta:
            ctaButton(model: model, palette: palette)
        case .legal(let legal):
            legalView(legal, model: model, palette: palette)
        case .spacer(let size):
            Color.clear
                .frame(height: CGFloat(min(max(size, 4), 64)))
                .accessibilityHidden(true)
        case .countdown(let countdown):
            if let timer = viewModel.countdown {
                PaywallCountdownView(timer: timer, component: countdown, model: model, packageID: selected, palette: palette)
            }
        case .video(let video):
            PaywallVideoView(
                component: video,
                label: model.optionalText(video.altKey, packageID: selected),
                strings: model.sdkStrings,
                cornerRadius: model.cornerRadius,
                palette: palette
            )
        case .carousel(let carousel):
            PaywallCarouselView(component: carousel, model: model, packageID: selected, palette: palette)
        case .tabs:
            PaywallTabsView(model: model, palette: palette, isDisabled: viewModel.isBusy) { viewModel.selectTab($0) }
        case .unknown:
            EmptyView()
        }
    }

    private func imageView(_ image: PaywallImageComponent, model: PaywallRenderModel, palette: PaywallResolvedPalette) -> some View {
        PaywallRemoteImage(
            url: image.url,
            aspectRatio: image.aspectRatio,
            fit: image.fit,
            label: model.optionalText(image.altKey, packageID: viewModel.selectedPackageID),
            cornerRadius: model.cornerRadius,
            placeholder: palette.surface
        )
    }

    private func featuresView(_ items: [PaywallFeatureItem], model: PaywallRenderModel, palette: PaywallResolvedPalette) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: PaywallRenderModel.symbolName(for: item.icon))
                        .font(.title3)
                        .foregroundColor(Color(palette.accent))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.text(item.titleKey, packageID: viewModel.selectedPackageID))
                            .font(.headline)
                            .foregroundColor(Color(palette.text))
                        if let bodyKey = item.bodyKey {
                            Text(model.text(bodyKey, packageID: viewModel.selectedPackageID))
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

    @ViewBuilder
    private func packagesView(model: PaywallRenderModel, palette: PaywallResolvedPalette) -> some View {
        switch model.packagesComponent.style {
        case .list:
            VStack(spacing: 10) {
                ForEach(model.packageOptions) { option in
                    packageButton(option, model: model, palette: palette, isCard: false)
                }
            }
        case .cards:
            HStack(alignment: .top, spacing: 10) {
                ForEach(model.packageOptions) { option in
                    packageButton(option, model: model, palette: palette, isCard: true)
                }
            }
        }
    }

    private func packageButton(_ option: PaywallPackageOption, model: PaywallRenderModel, palette: PaywallResolvedPalette, isCard: Bool) -> some View {
        let isSelected = viewModel.selectedPackageID == option.id
        let shape = RoundedRectangle(cornerRadius: model.cornerRadius, style: .continuous)
        return Button {
            viewModel.selectedPackageID = option.id
        } label: {
            packageLabel(option, model: model, palette: palette, isCard: isCard, isSelected: isSelected)
                .padding(14)
                .frame(maxWidth: .infinity, alignment: isCard ? .center : .leading)
                .background(Color(palette.surface))
                .clipShape(shape)
                .overlay(shape.stroke(Color(isSelected ? palette.accent : palette.border), lineWidth: isSelected ? 2 : 1))
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .disabled(viewModel.isBusy)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(model.accessibilityLabel(for: option)))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : [.isButton])
    }

    @ViewBuilder
    private func packageLabel(_ option: PaywallPackageOption, model: PaywallRenderModel, palette: PaywallResolvedPalette, isCard: Bool, isSelected: Bool) -> some View {
        let badge = model.badgeText(for: option)
        let texts = VStack(alignment: isCard ? .center : .leading, spacing: 4) {
            if let badge {
                Text(badge)
                    .font(.caption.bold())
                    .foregroundColor(Color(palette.onAccent))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color(palette.accent)))
            }
            Text(option.title)
                .font(.headline)
                .foregroundColor(Color(palette.text))
            Text(option.priceLine)
                .font(.subheadline)
                .foregroundColor(Color(palette.text))
            if let perMonth = option.pricePerMonthLine {
                Text(perMonth)
                    .font(.footnote)
                    .foregroundColor(Color(palette.secondaryText))
            }
        }
        .multilineTextAlignment(isCard ? .center : .leading)
        if isCard {
            texts
        } else {
            HStack(spacing: 12) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundColor(Color(isSelected ? palette.accent : palette.border))
                texts
                Spacer(minLength: 0)
            }
        }
    }

    private func ctaButton(model: PaywallRenderModel, palette: PaywallResolvedPalette) -> some View {
        let title = model.ctaText(packageID: viewModel.selectedPackageID)
        return Button {
            startPurchase()
        } label: {
            ZStack {
                Text(title)
                    .font(.headline)
                    .multilineTextAlignment(.center)
                    .opacity(viewModel.isBusy ? 0 : 1)
                if viewModel.isBusy {
                    ProgressView()
                        .progressViewStyle(CircularProgressViewStyle(tint: Color(palette.onAccent)))
                }
            }
            .foregroundColor(Color(palette.onAccent))
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(Color(palette.accent))
            .clipShape(RoundedRectangle(cornerRadius: model.cornerRadius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(viewModel.isBusy || viewModel.selectedOption == nil)
        .accessibilityLabel(Text(title))
    }

    private func legalView(_ legal: PaywallLegalComponent, model: PaywallRenderModel, palette: PaywallResolvedPalette) -> some View {
        VStack(spacing: 10) {
            if let footnoteKey = legal.footnoteKey {
                Text(model.text(footnoteKey, packageID: viewModel.selectedPackageID))
                    .font(.caption)
                    .foregroundColor(Color(palette.secondaryText))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }
            Button(model.string("legal.restore")) {
                startRestore()
            }
            .font(.footnote.weight(.semibold))
            .foregroundColor(Color(palette.accent))
            .buttonStyle(.plain)
            .disabled(viewModel.isBusy)
            HStack(spacing: 16) {
                linkButton(model.string("legal.terms"), url: model.termsURL, palette: palette)
                linkButton(model.string("legal.privacy"), url: model.privacyURL, palette: palette)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func linkButton(_ title: String, url: URL?, palette: PaywallResolvedPalette) -> some View {
        Button(title) {
            // Koşullar ve Gizlilik sistem tarayıcısında açılır.
            if let url { openURL(url) }
        }
        .font(.footnote)
        .foregroundColor(Color(palette.secondaryText))
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isLink)
    }

    private func closeButton(label: String, palette: PaywallResolvedPalette) -> some View {
        Button {
            closeTapped()
        } label: {
            Image(systemName: "xmark")
                .font(.body.weight(.semibold))
                .foregroundColor(Color(palette.secondaryText))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.top, 4)
        .padding(.horizontal, 8)
        .disabled(viewModel.isBusy)
        .accessibilityLabel(Text(label))
    }

    // MARK: - Hata durumu

    private func failure(_ error: MonaryoError) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle")
                .font(.largeTitle)
                .foregroundColor(.secondary)
                .accessibilityHidden(true)
            Text(viewModel.strings.message(for: error, fallback: viewModel.strings.unavailable))
                .font(.body)
                .multilineTextAlignment(.center)
            Button {
                finish()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title)
                    .foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(viewModel.strings.close))
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Eylemler

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { viewModel.errorMessage != nil },
            set: { isPresented in
                if !isPresented { viewModel.errorMessage = nil }
            }
        )
    }

    private func startPurchase() {
        Task {
            guard case .purchased(let info)? = await viewModel.purchase() else { return }
            if let onPurchaseCompleted {
                onPurchaseCompleted(info)
            } else {
                finish()
            }
        }
    }

    private func startRestore() {
        Task {
            guard case .restored(let info)? = await viewModel.restore() else { return }
            onRestoreCompleted?(info)
        }
    }

    private func closeTapped() {
        viewModel.handleClose()
        if viewModel.presentExitOffer() {
            PaywallAccessibility.announceScreenChange()
        } else {
            finish()
        }
    }

    private func finish() {
        onDismiss?()
        dismiss()
    }
}

extension Offering {
    /// Bu teklifin paywall'u bu SDK ile çizilebilir mi denetler.
    ///
    /// - Throws: Paywall yoksa ya da mağazada hiç paket yoksa `MonaryoError.paywallUnavailable`, şema
    ///   desteklenmiyorsa `MonaryoError.unsupportedPaywallSchema`, belge bozuksa `MonaryoError.invalidPaywall`.
    public func validatePaywall() throws {
        _ = try PaywallRenderModel(offering: self, preferredLanguage: nil)
    }
}

extension Color {
    init(_ color: PaywallColor) {
        self.init(.sRGB, red: color.red, green: color.green, blue: color.blue, opacity: color.alpha)
    }
}
