import Foundation
import StoreKit

/// Paket tipi; sözleşmedeki hazır paket kimliklerinden türetilir.
public enum PackageType: Sendable, Hashable {
    case annual
    case sixMonth
    case threeMonth
    case twoMonth
    case monthly
    case weekly
    case lifetime
    /// Hazır kimliklerin dışında serbest bir kimlik.
    case custom

    init(identifier: String) {
        switch identifier {
        case "$annual": self = .annual
        case "$six_month": self = .sixMonth
        case "$three_month": self = .threeMonth
        case "$two_month": self = .twoMonth
        case "$monthly": self = .monthly
        case "$weekly": self = .weekly
        case "$lifetime": self = .lifetime
        default: self = .custom
        }
    }
}

/// Satış ekranında gösterilecek, mağaza ürünüyle eşleştirilmiş paket.
public struct Package: Sendable, Identifiable {
    /// Paket kimliği (ör. `$annual`).
    public let identifier: String
    public let packageType: PackageType
    /// Paketin ait olduğu teklif kimliği.
    public let offeringIdentifier: String
    /// Mağaza ürünü ve yerel fiyat bilgisi.
    public let storeProduct: StoreProduct
    /// Aynı paketin web ödemesi fiyatı (sözleşme 3.11.1); yoksa `nil`. Yalnız bilgidir: bu SDK web ödemesi başlatmaz.
    public let webProduct: WebProduct?
    /// Paketin teklifine atanmış paywall; satın alma denemesi olaylarına eklenir (sözleşme 3.6.1).
    let paywallContext: PaywallContext?

    public var id: String { "\(offeringIdentifier)/\(identifier)" }

    /// StoreKit 2 ürünü.
    public var product: Product? { storeProduct.product }

    /// Kullanıcıya gösterilecek yerel fiyat (StoreKit `displayPrice`).
    public var localizedPriceString: String { storeProduct.localizedPriceString }

    init(
        identifier: String,
        offeringIdentifier: String,
        storeProduct: StoreProduct,
        webProduct: WebProduct? = nil,
        paywallContext: PaywallContext? = nil
    ) {
        self.identifier = identifier
        self.packageType = PackageType(identifier: identifier)
        self.offeringIdentifier = offeringIdentifier
        self.storeProduct = storeProduct
        self.webProduct = webProduct
        self.paywallContext = paywallContext
    }
}

/// Paketin web ödeme sağlayıcısındaki ürünü ve fiyatı (sözleşme 3.11.1). Fiyatı sunucu sağlayıcıdan okur.
public struct WebProduct: Sendable, Hashable, Codable {
    public let productId: String
    /// `stripe`, `paddle` ya da `iyzico`; yeni sağlayıcılar eklenebilir.
    public let provider: String
    /// Birim × 1.000.000.
    public let priceMicros: Int64
    /// ISO 4217 para birimi.
    public let currency: String
    /// ISO 8601 dönem (ör. `P1M`); tek seferlik üründe `nil`.
    public let period: String?
    /// ISO 8601 deneme süresi (ör. `P7D`); deneme yoksa `nil`.
    public let trialPeriod: String?
}

/// Bir teklif ve mağazada bulunan paketleri.
public struct Offering: Sendable, Identifiable {
    public let identifier: String
    /// Monaryo panelinde girilen açıklama.
    public let serverDescription: String
    public let metadata: [String: JSONValue]
    /// Mağazada bulunan paketler (sunucudaki sırayla).
    public let availablePackages: [Package]
    /// Teklife bağlı yayınlanmış paywall; yoksa `nil` (sözleşme 3.4.1).
    public let paywall: PaywallInfo?

    public var id: String { identifier }

    init(
        identifier: String,
        serverDescription: String,
        metadata: [String: JSONValue],
        availablePackages: [Package],
        paywall: PaywallInfo? = nil
    ) {
        self.identifier = identifier
        self.serverDescription = serverDescription
        self.metadata = metadata
        self.availablePackages = availablePackages
        self.paywall = paywall
    }

    /// Aynı teklifin verilen paywall'u taşıyan kopyası; satın alma denemeleri de o paywall'a yazılır.
    func with(paywall: PaywallInfo?) -> Offering {
        let context = paywall.map(PaywallContext.init)
        return Offering(
            identifier: identifier,
            serverDescription: serverDescription,
            metadata: metadata,
            availablePackages: availablePackages.map {
                Package(
                    identifier: $0.identifier,
                    offeringIdentifier: $0.offeringIdentifier,
                    storeProduct: $0.storeProduct,
                    webProduct: $0.webProduct,
                    paywallContext: context
                )
            },
            paywall: paywall
        )
    }

    public func package(identifier: String) -> Package? {
        availablePackages.first { $0.identifier == identifier }
    }

    public var annual: Package? { availablePackages.first { $0.packageType == .annual } }
    public var sixMonth: Package? { availablePackages.first { $0.packageType == .sixMonth } }
    public var threeMonth: Package? { availablePackages.first { $0.packageType == .threeMonth } }
    public var twoMonth: Package? { availablePackages.first { $0.packageType == .twoMonth } }
    public var monthly: Package? { availablePackages.first { $0.packageType == .monthly } }
    public var weekly: Package? { availablePackages.first { $0.packageType == .weekly } }
    public var lifetime: Package? { availablePackages.first { $0.packageType == .lifetime } }
}

/// Uygulamanın tüm teklifleri.
public struct Offerings: Sendable {
    /// Paneldeki geçerli teklif.
    public let current: Offering?
    /// Kimliğe göre tüm teklifler.
    public let all: [String: Offering]
    /// Abone bir deneye atanmışsa deney ve varyant; aksi halde `nil`.
    public let experiment: OfferingsExperiment?

    init(current: Offering?, all: [String: Offering], experiment: OfferingsExperiment? = nil) {
        self.current = current
        self.all = all
        self.experiment = experiment
    }

    public subscript(identifier: String) -> Offering? {
        all[identifier]
    }
}

/// Abonenin atandığı deney (sözleşme 3.4.1).
public struct OfferingsExperiment: Sendable, Hashable {
    public let id: String
    public let variant: String
}

/// Teklife bağlı paywall'un üst bilgisi ve belgesi.
public struct PaywallInfo: Sendable {
    /// Paywall kimliği.
    public let id: String
    /// Yayınlanmış sürüm numarası.
    public let version: Int
    /// Abone bir deneye atanmışsa deney kimliği.
    public let experimentId: String?
    /// Abone bir deneye atanmışsa varyant.
    public let variant: String?
    /// Paywall'un geldiği yerleşim (`offerings(placement:)`); yerleşimsiz isteklerde ve eski sunucularda `nil`.
    public let placement: String?
    /// Belgenin şema sürümü; okunamazsa `nil`.
    public let schemaVersion: Int?
    /// Kullanıcı satın almadan kapatınca gösterilecek ikinci ekran; tanımlı değilse `nil`. `PaywallView` kendisi gösterir.
    public var exitOffer: PaywallExitOffer? { exitOffers.first }
    /// Belgenin geçebileceği teklifler (ör. geri sayım bitince), kimliğe göre; bu teklifler kendi paywall'larını taşımaz.
    public let linkedOfferings: [String: Offering]
    /// Değer türü kendini içeremeyeceğinden en çok bir öğelik dizide tutulur.
    private let exitOffers: [PaywallExitOffer]
    /// Ham belge (JSON).
    let rawDocument: JSONValue

    init(
        id: String,
        version: Int,
        experimentId: String?,
        variant: String?,
        placement: String? = nil,
        rawDocument: JSONValue,
        linkedOfferings: [String: Offering] = [:],
        exitOffer: PaywallExitOffer? = nil
    ) {
        self.id = id
        self.version = version
        self.experimentId = experimentId
        self.variant = variant
        self.placement = placement
        self.rawDocument = rawDocument
        self.linkedOfferings = linkedOfferings
        self.exitOffers = exitOffer.map { [$0] } ?? []
        if case .object(let object) = rawDocument, let number = object["schemaVersion"]?.numberValue {
            self.schemaVersion = Int(exactly: number)
        } else {
            self.schemaVersion = nil
        }
    }

    /// SDK bu paywall'u çizebilir mi (şema sürümü destekleniyor mu)?
    public var isSupported: Bool {
        guard let schemaVersion else { return false }
        return schemaVersion <= PaywallDocument.supportedSchemaVersion
    }

    /// Belgeyi tip güvenli modele çözer.
    ///
    /// - Throws: Şema sürümü desteklenmiyorsa `MonaryoError.unsupportedPaywallSchema`, belge bozuksa
    ///   `MonaryoError.invalidPaywall`.
    public func document() throws -> PaywallDocument {
        let data: Data
        do {
            data = try JSONEncoder().encode(rawDocument)
        } catch {
            throw MonaryoError.invalidPaywall(reason: String(describing: error))
        }
        return try PaywallDocument.decode(from: data)
    }
}
