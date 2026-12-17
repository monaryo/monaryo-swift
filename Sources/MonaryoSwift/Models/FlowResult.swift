import Foundation

/// Kapanan karşılama akışının sonucu (sözleşme 7.4).
public struct FlowResult: Sendable, Equatable {
    public enum Status: String, Sendable {
        /// Akış tamamlandı.
        case completed
        /// Akış tamamlanmadan kapatıldı.
        case dismissed
    }

    public let status: Status
    /// Soru kimliği → seçenek kimlikleri (belge sırasıyla). Yalnız ilerlenerek gönderilen yanıtları içerir; atlanan ya da
    /// temizlenen soru bulunmaz.
    public let answers: [String: [String]]
    /// Akışın bittiği ekranın kimliği.
    public let lastScreenID: String
}

/// `presentFlow`, `FlowView` ve `FlowViewController` seçenekleri.
public struct FlowOptions: Sendable {
    /// `requestNotifications` eyleminde çağrılır. Bildirim iznini uygulama ister ve verilip verilmediğini döndürür; SDK izin
    /// istemez. Verilmezse akış hemen sürer.
    public var onRequestNotifications: (@MainActor @Sendable () async -> Bool)?
    /// Verilirse akıştaki bağlantıları uygulama açar; verilmezse sistem tarayıcısı kullanılır.
    public var onOpenURL: (@MainActor @Sendable (URL) -> Void)?

    public init(
        onRequestNotifications: (@MainActor @Sendable () async -> Bool)? = nil,
        onOpenURL: (@MainActor @Sendable (URL) -> Void)? = nil
    ) {
        self.onRequestNotifications = onRequestNotifications
        self.onOpenURL = onOpenURL
    }
}
