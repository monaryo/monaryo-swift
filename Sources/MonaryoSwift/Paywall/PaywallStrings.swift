import Foundation

/// SDK'nın kendi ürettiği paywall metinleri; belgede bulunmayan düğmelerin erişilebilirlik etiketleridir. Seçilen paywall yerel
/// ayarının diliyle eşleşir, tabloda olmayan dil İngilizceye düşer.
struct PaywallStrings: Sendable, Equatable {
    let playVideo: String
    let pauseVideo: String

    static func forLocale(_ localeTag: String) -> PaywallStrings {
        let language = localeTag.split(separator: "-").first.map { $0.lowercased() } ?? ""
        return table[language] ?? english
    }

    private static let english = PaywallStrings(playVideo: "Play video", pauseVideo: "Pause video")

    static let table: [String: PaywallStrings] = [
        "en": english,
        "tr": PaywallStrings(playVideo: "Videoyu oynat", pauseVideo: "Videoyu duraklat"),
        "de": PaywallStrings(playVideo: "Video abspielen", pauseVideo: "Video pausieren"),
        "fr": PaywallStrings(playVideo: "Lire la vidéo", pauseVideo: "Mettre la vidéo en pause"),
        "es": PaywallStrings(playVideo: "Reproducir vídeo", pauseVideo: "Pausar vídeo"),
        "it": PaywallStrings(playVideo: "Riproduci video", pauseVideo: "Metti in pausa il video"),
        "pt": PaywallStrings(playVideo: "Reproduzir vídeo", pauseVideo: "Pausar vídeo"),
        "nl": PaywallStrings(playVideo: "Video afspelen", pauseVideo: "Video pauzeren"),
        "ru": PaywallStrings(playVideo: "Воспроизвести видео", pauseVideo: "Приостановить видео"),
        "ja": PaywallStrings(playVideo: "動画を再生", pauseVideo: "動画を一時停止"),
        "zh": PaywallStrings(playVideo: "播放视频", pauseVideo: "暂停视频"),
        "ko": PaywallStrings(playVideo: "동영상 재생", pauseVideo: "동영상 일시중지"),
        "ar": PaywallStrings(playVideo: "تشغيل الفيديو", pauseVideo: "إيقاف الفيديو مؤقتًا"),
    ]
}
