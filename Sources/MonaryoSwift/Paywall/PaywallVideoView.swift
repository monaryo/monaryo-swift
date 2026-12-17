import AVFoundation
import Network
import SwiftUI

/// Video: sessizse kendiliğinden başlar; sesli video, azaltılmış hareket ve Düşük Veri Modu kullanıcının başlatmasını bekler ve
/// dosya o ana dek indirilmez. Dokunmak duraklatır ve sürdürür; oynatılamayan videonun kapağı kalır.
struct PaywallVideoView: View {
    let component: PaywallVideoComponent
    let label: String?
    let strings: PaywallStrings
    let cornerRadius: Double
    let palette: PaywallResolvedPalette

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var player: PaywallVideoPlayer

    init(component: PaywallVideoComponent, label: String?, strings: PaywallStrings, cornerRadius: Double, palette: PaywallResolvedPalette) {
        self.component = component
        self.label = label
        self.strings = strings
        self.cornerRadius = cornerRadius
        self.palette = palette
        _player = StateObject(wrappedValue: PaywallVideoPlayer(component: component))
    }

    var body: some View {
        if player.failed {
            poster(label: label)
        } else {
            Button { player.toggle() } label: {
                Color(palette.surface)
                    .aspectRatio(PaywallLayout.ratio(component.aspectRatio), contentMode: .fit)
                    .frame(maxWidth: .infinity)
                    .overlay(PaywallPlayerLayerView(player: player.player, fit: component.fit) { player.hasFrame = true })
                    .overlay {
                        if !player.hasFrame { poster(label: nil) }
                    }
                    .overlay {
                        if !player.isPlaying { playSymbol }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text([label, action].compactMap { $0 }.joined(separator: ", ")))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { player.toggle() }
            .task { await player.autoplay(reduceMotion: reduceMotion) }
            .onDisappear { player.stop() }
            #if canImport(UIKit) && !os(watchOS)
            // Arka planda duran video uygulamaya dönülünce sürer.
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in player.resume() }
            #endif
        }
    }

    private var action: String { player.isPlaying ? strings.pauseVideo : strings.playVideo }

    private func poster(label: String?) -> some View {
        PaywallRemoteImage(
            url: component.posterUrl,
            aspectRatio: component.aspectRatio,
            fit: component.fit,
            label: label,
            cornerRadius: cornerRadius,
            placeholder: palette.surface
        )
    }

    private var playSymbol: some View {
        Image(systemName: "play.fill")
            .font(.title2)
            .foregroundColor(Color(palette.onAccent))
            .frame(width: 56, height: 56)
            .background(Circle().fill(Color(palette.accent)))
    }
}

/// Tek videonun oynatıcısı.
@MainActor
final class PaywallVideoPlayer: ObservableObject {
    let player = AVPlayer()
    /// Oynatma istendi mi; yüklenirken de `true` kalır.
    @Published private(set) var isPlaying = false
    /// İlk kare çizildi; o ana dek kapak görünür.
    @Published var hasFrame = false
    @Published private(set) var failed = false

    private let component: PaywallVideoComponent
    private let logger = MonaryoLogger(category: "Paywall")
    private var observers: [NSObjectProtocol] = []
    private var statusObservation: NSKeyValueObservation?
    private var autoplayDecided = false
    #if os(iOS)
    private var changedAudioCategory = false
    #endif

    init(component: PaywallVideoComponent) {
        self.component = component
        player.isMuted = component.muted
        player.preventsDisplaySleepDuringVideoPlayback = false
    }

    /// Sessiz videoyu başlatır; hareket azaltılmışsa ya da Düşük Veri Modu açıksa kullanıcının başlatması beklenir.
    func autoplay(reduceMotion: Bool) async {
        guard !autoplayDecided, component.muted, !reduceMotion else { return }
        autoplayDecided = true
        guard !(await Self.isLowDataMode()), !Task.isCancelled, !isPlaying else { return }
        play()
    }

    func toggle() {
        if isPlaying {
            isPlaying = false
            player.pause()
        } else {
            play()
        }
    }

    func resume() {
        if isPlaying { player.play() }
    }

    func stop() {
        isPlaying = false
        player.pause()
        player.replaceCurrentItem(with: nil)
        statusObservation = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        hasFrame = false
        autoplayDecided = false
        restoreAudioCategory()
    }

    private func play() {
        guard !failed else { return }
        if player.currentItem == nil { load() }
        guard !failed else { return }
        keepOtherAudioPlaying()
        isPlaying = true
        player.play()
    }

    private func load() {
        guard let url = URL(string: component.url) else {
            fail("adres geçersiz")
            return
        }
        let item = AVPlayerItem(url: url)
        statusObservation = item.observe(\.status) { [weak self] item, _ in
            guard item.status == .failed else { return }
            let reason = item.error.map(MonaryoLogger.describe) ?? "bilinmeyen hata"
            Task { @MainActor in self?.fail(reason) }
        }
        observers = [
            NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.finished() }
            },
            NotificationCenter.default.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.fail("oynatma kesildi") }
            },
        ]
        player.replaceCurrentItem(with: item)
    }

    private func finished() {
        player.seek(to: .zero)
        if component.loop, isPlaying {
            player.play()
        } else {
            isPlaying = false
        }
    }

    private func fail(_ reason: String) {
        logger.warn("Paywall videosu oynatılamadı (\(reason)); kapak görseli gösteriliyor.")
        stop()
        failed = true
    }

    /// Sessiz video, kullanıcının dinlediği müziği kesmemeli. Uygulama kendi ses kipini seçtiyse dokunulmaz.
    private func keepOtherAudioPlaying() {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        guard component.muted, !changedAudioCategory, session.category == .soloAmbient else { return }
        do {
            try session.setCategory(.ambient)
            changedAudioCategory = true
        } catch {
            logger.info("Ses kipi değiştirilemedi: \(MonaryoLogger.describe(error))")
        }
        #endif
    }

    private func restoreAudioCategory() {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        guard changedAudioCategory else { return }
        changedAudioCategory = false
        guard session.category == .ambient else { return }
        do {
            try session.setCategory(.soloAmbient)
        } catch {
            logger.info("Ses kipi geri alınamadı: \(MonaryoLogger.describe(error))")
        }
        #endif
    }

    /// Düşük Veri Modu açık mı (`NWPath.isConstrained`).
    private static func isLowDataMode() async -> Bool {
        let monitor = NWPathMonitor()
        let paths = AsyncStream<Bool> { continuation in
            monitor.pathUpdateHandler = { path in
                continuation.yield(path.isConstrained)
                continuation.finish()
            }
            monitor.start(queue: DispatchQueue(label: "com.monaryo.sdk.paywall.network"))
        }
        defer { monitor.cancel() }
        for await isConstrained in paths { return isConstrained }
        return false
    }
}

// MARK: - AVPlayerLayer

#if canImport(UIKit) && !os(watchOS)
private struct PaywallPlayerLayerView: UIViewRepresentable {
    final class LayerView: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var readyObservation: NSKeyValueObservation?
    }

    let player: AVPlayer
    let fit: PaywallImageComponent.Fit
    let onFirstFrame: @MainActor () -> Void

    func makeUIView(context: Context) -> LayerView {
        let view = LayerView()
        if let layer = view.layer as? AVPlayerLayer {
            view.readyObservation = configure(layer)
        }
        return view
    }

    func updateUIView(_ view: LayerView, context: Context) {}
}
#elseif canImport(AppKit)
private struct PaywallPlayerLayerView: NSViewRepresentable {
    final class LayerView: NSView {
        var readyObservation: NSKeyValueObservation?
    }

    let player: AVPlayer
    let fit: PaywallImageComponent.Fit
    let onFirstFrame: @MainActor () -> Void

    func makeNSView(context: Context) -> LayerView {
        let view = LayerView()
        let layer = AVPlayerLayer()
        view.layer = layer
        view.wantsLayer = true
        view.readyObservation = configure(layer)
        return view
    }

    func updateNSView(_ view: LayerView, context: Context) {}
}
#endif

extension PaywallPlayerLayerView {
    private func configure(_ layer: AVPlayerLayer) -> NSKeyValueObservation {
        layer.player = player
        layer.videoGravity = fit == .contain ? .resizeAspect : .resizeAspectFill
        let onFirstFrame = onFirstFrame
        return layer.observe(\.isReadyForDisplay) { layer, _ in
            guard layer.isReadyForDisplay else { return }
            Task { @MainActor in onFirstFrame() }
        }
    }
}
