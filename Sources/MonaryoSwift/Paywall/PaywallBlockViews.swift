import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

// MARK: - Uzak görsel

struct PaywallRemoteImage: View {
    let url: String
    let aspectRatio: Double
    let fit: PaywallImageComponent.Fit
    /// Ekran okuyucu etiketi; `nil` ise görsel dekoratiftir ve atlanır.
    let label: String?
    let cornerRadius: Double
    let placeholder: PaywallColor

    var body: some View {
        let view = Color(placeholder)
            .aspectRatio(PaywallLayout.ratio(aspectRatio), contentMode: .fit)
            .frame(maxWidth: .infinity)
            .overlay(
                AsyncImage(url: URL(string: url)) { phase in
                    if let loaded = phase.image {
                        if fit == .cover {
                            loaded.resizable().scaledToFill()
                        } else {
                            loaded.resizable().scaledToFit()
                        }
                    } else {
                        Color(placeholder)
                    }
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        if let label {
            view
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(label))
                .accessibilityAddTraits(.isImage)
        } else {
            view.accessibilityHidden(true)
        }
    }
}

enum PaywallLayout {
    static func ratio(_ value: Double) -> CGFloat { CGFloat(min(max(value, 0.25), 4)) }
}

enum PaywallAccessibility {
    /// Ekran yerinde değiştiğinde ekran okuyucu yeni içeriğin başına gider.
    @MainActor
    static func announceScreenChange() {
        #if canImport(UIKit) && !os(watchOS)
        UIAccessibility.post(notification: .screenChanged, argument: nil)
        #endif
    }

    @MainActor
    static var isVoiceOverRunning: Bool {
        #if canImport(UIKit) && !os(watchOS)
        return UIAccessibility.isVoiceOverRunning
        #elseif canImport(AppKit)
        return NSWorkspace.shared.isVoiceOverEnabled
        #else
        return false
        #endif
    }
}

// MARK: - Geri sayım

/// Kalan süre ya da süre dolduysa bitiş metni; her saniye değişen değer ekran okuyucuya duyurulmaz.
struct PaywallCountdownView: View {
    @ObservedObject var timer: PaywallCountdownTimer
    let component: PaywallCountdownComponent
    let model: PaywallRenderModel
    let packageID: String?
    let palette: PaywallResolvedPalette

    var body: some View {
        VStack(spacing: 2) {
            if timer.state.ended {
                if case .text(let key) = component.onEnd {
                    Text(model.text(key, packageID: packageID))
                        .font(.headline)
                        .foregroundColor(Color(palette.text))
                }
            } else {
                if let label = model.optionalText(component.labelKey, packageID: packageID) {
                    Text(label)
                        .font(.subheadline)
                        .foregroundColor(Color(palette.secondaryText))
                }
                Text(timer.state.formatted(locale: model.locale))
                    .font(.title2.bold().monospacedDigit())
                    .foregroundColor(Color(palette.text))
            }
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(Color(palette.surface))
        .clipShape(RoundedRectangle(cornerRadius: model.cornerRadius, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }
}

// MARK: - Sekmeler

struct PaywallTabsView: View {
    let model: PaywallRenderModel
    let palette: PaywallResolvedPalette
    let isDisabled: Bool
    let onSelect: (String) -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: model.cornerRadius, style: .continuous)
        HStack(spacing: 4) {
            ForEach(model.tabs) { tab in
                let isSelected = tab.id == model.selectedTab?.id
                Button { onSelect(tab.id) } label: {
                    Text(model.string(tab.labelKey))
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(Color(isSelected ? palette.onAccent : palette.text))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, minHeight: 44, maxHeight: .infinity)
                        .background(isSelected ? Color(palette.accent) : Color.clear)
                        .clipShape(shape)
                        .contentShape(shape)
                }
                .buttonStyle(.plain)
                .disabled(isDisabled)
                .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : [.isButton])
            }
        }
        .padding(4)
        // Uzun etiket iki satıra inince öbür sekmeler de aynı yüksekliği alır.
        .fixedSize(horizontal: false, vertical: true)
        .background(Color(palette.surface))
        .clipShape(shape)
    }
}

// MARK: - Karusel

/// Kaydırılan sayfalar. Kullanıcı dokununca, hareket azaltılmışken ve VoiceOver açıkken kendiliğinden ilerlemez.
struct PaywallCarouselView: View {
    let component: PaywallCarouselComponent
    let model: PaywallRenderModel
    let packageID: String?
    let palette: PaywallResolvedPalette

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var index = 0
    @State private var touched = false
    @GestureState private var drag: CGFloat = 0

    private static let spacing: CGFloat = 16

    private var pages: [PaywallCarouselComponent.Page] { component.pages }
    private var isRightToLeft: Bool { model.isRightToLeft }
    private var animation: Animation? { reduceMotion ? nil : .easeInOut(duration: 0.3) }

    var body: some View {
        VStack(spacing: 10) {
            pager
            if pages.count > 1 { dots }
        }
        .frame(maxWidth: .infinity)
        .task(id: touched) { await autoAdvance() }
    }

    /// En uzun sayfanın yüksekliği baştan ayrılır; içerik sayfa değişince oynamaz.
    private var pager: some View {
        ZStack(alignment: .top) {
            ForEach(pages.indices, id: \.self) { page(pages[$0], isMeasuring: true) }
        }
        .frame(maxWidth: .infinity)
        .hidden()
        .accessibilityHidden(true)
        .overlay(GeometryReader { proxy in slides(width: proxy.size.width) })
        .clipped()
    }

    private func slides(width: CGFloat) -> some View {
        // Konumlar elle hesaplandığından düzen yönü sabitlenir; sayfaların içeriği kendi yönünü korur.
        ZStack(alignment: .topLeading) {
            ForEach(pages.indices, id: \.self) { position in
                page(pages[position], isMeasuring: false)
                    .environment(\.layoutDirection, isRightToLeft ? .rightToLeft : .leftToRight)
                    .frame(width: width)
                    .offset(x: CGFloat(position - index) * (width + Self.spacing) * (isRightToLeft ? -1 : 1) + drag)
                    .accessibilityHidden(position != index)
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .contentShape(Rectangle())
        .gesture(swipe(width: width))
    }

    private func swipe(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 16)
            .updating($drag) { value, state, _ in
                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                state = value.translation.width
            }
            .onEnded { value in
                touched = true
                let translation = value.translation
                guard abs(translation.width) > abs(translation.height) else { return }
                let forward = isRightToLeft ? value.predictedEndTranslation.width : -value.predictedEndTranslation.width
                guard abs(forward) > width / 3 else { return }
                move(to: index + (forward > 0 ? 1 : -1))
            }
    }

    private func move(to target: Int) {
        guard pages.indices.contains(target) else { return }
        withAnimation(animation) { index = target }
    }

    private func autoAdvance() async {
        guard let seconds = component.autoAdvanceSeconds, !touched, pages.count > 1 else { return }
        while (try? await Task.sleep(nanoseconds: UInt64(seconds) * 1_000_000_000)) != nil {
            if reduceMotion || PaywallAccessibility.isVoiceOverRunning { continue }
            move(to: (index + 1) % pages.count)
        }
    }

    private func page(_ page: PaywallCarouselComponent.Page, isMeasuring: Bool) -> some View {
        VStack(spacing: 6) {
            if let url = page.url {
                if isMeasuring {
                    Color.clear.aspectRatio(PaywallLayout.ratio(component.aspectRatio), contentMode: .fit)
                } else {
                    PaywallRemoteImage(
                        url: url,
                        aspectRatio: component.aspectRatio,
                        fit: component.fit,
                        label: model.optionalText(page.altKey, packageID: packageID),
                        cornerRadius: model.cornerRadius,
                        placeholder: palette.surface
                    )
                }
            }
            if let title = model.optionalText(page.titleKey, packageID: packageID) {
                Text(title)
                    .font(.headline)
                    .foregroundColor(Color(palette.text))
            }
            if let text = model.optionalText(page.textKey, packageID: packageID) {
                Text(text)
                    .font(.subheadline)
                    .foregroundColor(Color(palette.secondaryText))
            }
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
    }

    private var dots: some View {
        HStack(spacing: 0) {
            ForEach(pages.indices, id: \.self) { position in
                Circle()
                    .fill(Color(position == index ? palette.accent : palette.secondaryText).opacity(position == index ? 1 : 0.4))
                    .frame(width: 8, height: 8)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        touched = true
                        move(to: position)
                    }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityValue(Text("\(index + 1) / \(pages.count)"))
        .accessibilityAdjustableAction { direction in
            touched = true
            switch direction {
            case .increment: move(to: index + 1)
            case .decrement: move(to: index - 1)
            @unknown default: break
            }
        }
    }
}
