import Foundation

/// Customer Center ekranının arayüzden bağımsız (saf) modeli: bölümler, satırlar, etiketler ve görünür eylemler.
/// SwiftUI görünümü yalnız bu modelin çıktısını çizer; tüm kararlar burada verilir ve birim testleriyle denetlenir.
struct CustomerCenterRenderModel: Sendable, Equatable {
    /// Bir satın alım satırı (abonelik ya da abonelik dışı etkin hak).
    struct Row: Sendable, Equatable, Identifiable {
        let id: String
        let productID: String
        /// Satır başlığı: ürüne bağlı hak kimlikleri, yoksa ürün kimliği.
        let title: String
        /// Başlık ürün kimliği değilse ürün kimliği.
        let subtitle: String?
        let statusText: String
        /// Abonelik durumu; abonelik dışı haklarda `nil`.
        let status: SubscriptionStatus?
        /// Etkin, ek sürede ya da ödeme yeniden denemesinde mi?
        let isActive: Bool
        /// "… tarihinde yenilenir" gibi tarih satırı; tarih yoksa `nil`.
        let dateText: String?
        let storeText: String
        let badges: [String]
        /// "İade iste" düğmesi gösterilsin mi (Apple, Test Store değil)?
        let showsRefund: Bool
        /// Ekran okuyucu etiketi.
        let accessibilityLabel: String
    }

    /// Eylem satırı.
    struct Action: Sendable, Equatable, Identifiable {
        enum Kind: Sendable, Equatable {
            /// Abonelik yönetimi: önce App Store ekranı (`useAppStoreSheet`), olmazsa `fallbackURL`.
            case manageSubscriptions(useAppStoreSheet: Bool, fallbackURL: URL?)
            /// İptal akışı (konsolda açıksa); mağazaya geçiş adresi `manageSubscriptions` ile aynı anlamdadır.
            case cancelSubscription(CustomerCenterTarget, useAppStoreSheet: Bool, fallbackURL: URL?)
            case restorePurchases
            case contactSupport(URL)
        }

        let kind: Kind
        let title: String

        var id: String {
            switch kind {
            case .manageSubscriptions: return "manage"
            case .cancelSubscription: return "cancel"
            case .restorePurchases: return "restore"
            case .contactSupport: return "support"
            }
        }
    }

    static let playSubscriptionsURL = URL(string: "https://play.google.com/store/account/subscriptions")

    let strings: CustomerCenterStrings
    let title: String
    let purchasesSectionTitle: String
    let actionsSectionTitle: String
    let rows: [Row]
    /// Etkin satın alım yoksa boş durum gösterilir.
    let showsEmptyState: Bool
    let emptyTitle: String
    let emptyMessage: String
    let actions: [Action]
    /// Yenilenen ve bu cihazdan yönetilebilen abonelik için iptal eylemi; `cancelFlowEnabled` ise `actions` içinde de yer alır.
    let cancelAction: Action?
    /// Etkin web aboneliği varsa ve yönetim adresi yoksa, nereden yönetileceğini anlatan metin (sözleşme 3.11).
    let webManagementNotice: String?

    /// - Parameters:
    ///   - customerInfo: Gösterilecek abone bilgisi.
    ///   - appUserID: Destek e-postası konu satırına yazılır.
    ///   - options: Destek iletişimi ve metin seçenekleri.
    ///   - strings: Seçilmiş dildeki metinler.
    ///   - dateLocale: Tarihlerin biçimlendirildiği yerel ayar (cihaz yereli).
    ///   - timeZone: Tarihlerin gösterildiği saat dilimi.
    ///   - supportsAppStoreManagement: Platform App Store abonelik yönetimi ekranını gösterebiliyor mu (iOS)?
    ///   - cancelFlowEnabled: Konsolda iptal akışı açık mı? Kapalıysa ekran yalnız "Aboneliği yönet" ile kalır.
    init(
        customerInfo: CustomerInfo,
        appUserID: String,
        options: CustomerCenterOptions,
        strings: CustomerCenterStrings,
        dateLocale: Locale = .current,
        timeZone: TimeZone = .current,
        supportsAppStoreManagement: Bool,
        cancelFlowEnabled: Bool = false
    ) {
        self.strings = strings
        title = strings.string("title")
        purchasesSectionTitle = strings.string("section.purchases")
        actionsSectionTitle = strings.string("section.actions")
        emptyTitle = strings.string("empty.title")
        emptyMessage = strings.string("empty.message")

        let rows = Self.makeRows(customerInfo: customerInfo, strings: strings, dateLocale: dateLocale, timeZone: timeZone)
        self.rows = rows
        showsEmptyState = !rows.contains { $0.isActive }

        var actions: [Action] = []
        var canManage = false
        let activeSubscriptions = customerInfo.subscriptions.filter { Self.isActive($0.status) }
        if !activeSubscriptions.isEmpty || customerInfo.managementURL != nil {
            let hasActiveApple = activeSubscriptions.contains { $0.store == .apple }
            let hasActiveGoogle = activeSubscriptions.contains { $0.store == .google }
            let fallback = customerInfo.managementURL ?? (hasActiveGoogle ? Self.playSubscriptionsURL : nil)
            let useSheet = supportsAppStoreManagement && hasActiveApple
            if useSheet || fallback != nil {
                canManage = true
                actions.append(Action(
                    kind: .manageSubscriptions(useAppStoreSheet: useSheet, fallbackURL: fallback),
                    title: strings.string("action.manage")
                ))
            }
        }
        cancelAction = Self.makeCancelAction(
            subscriptions: activeSubscriptions,
            managementURL: customerInfo.managementURL,
            supportsAppStoreManagement: supportsAppStoreManagement,
            strings: strings
        )
        if cancelFlowEnabled, let cancelAction { actions.append(cancelAction) }
        actions.append(Action(kind: .restorePurchases, title: strings.string("action.restore")))
        if let supportURL = Self.supportURL(options: options, appUserID: appUserID, strings: strings) {
            actions.append(Action(kind: .contactSupport(supportURL), title: strings.string("action.support")))
        }
        self.actions = actions
        // App Store ya da Play yönetim ekranı web aboneliğini göstermez; yalnız web aboneliği olan kullanıcıya yol gösterilir.
        let hasActiveWeb = activeSubscriptions.contains { $0.store.isWeb }
        webManagementNotice = hasActiveWeb && !canManage ? strings.string("manage.web_notice") : nil
    }

    /// Önce App Store aboneliği seçilir; Google aboneliği Play sayfasında, ötekiler sunucunun yönetim adresinde iptal edilir.
    private static func makeCancelAction(
        subscriptions: [SubscriptionInfo],
        managementURL: URL?,
        supportsAppStoreManagement: Bool,
        strings: CustomerCenterStrings
    ) -> Action? {
        let renewing = subscriptions.filter { $0.willRenew && !$0.isTestStore }
        guard let subscription = renewing.first(where: { $0.store == .apple }) ?? renewing.first else { return nil }
        let useSheet = supportsAppStoreManagement && subscription.store == .apple
        let onlyStore = !subscriptions.contains { $0.store != subscription.store }
        let fallback = (onlyStore ? managementURL : nil) ?? (subscription.store == .google ? playSubscriptionsURL : nil)
        guard useSheet || fallback != nil else { return nil }
        return Action(
            kind: .cancelSubscription(
                CustomerCenterTarget(productID: subscription.productID, store: subscription.storeIdentifier),
                useAppStoreSheet: useSheet,
                fallbackURL: fallback
            ),
            title: strings.string("action.cancel")
        )
    }

    // MARK: - Satırlar

    static func isActive(_ status: SubscriptionStatus) -> Bool {
        status == .active || status == .inGracePeriod || status == .inBillingRetry
    }

    private static func makeRows(
        customerInfo: CustomerInfo,
        strings: CustomerCenterStrings,
        dateLocale: Locale,
        timeZone: TimeZone
    ) -> [Row] {
        let formatter = DateFormatter()
        formatter.locale = dateLocale
        formatter.timeZone = timeZone
        formatter.dateStyle = .long
        formatter.timeStyle = .none
        let format: (Date) -> String = { formatter.string(from: $0) }

        // Aynı ürünün birden çok kaydı varsa en günceli (bitiş, yoksa satın alma tarihi en geç olan) gösterilir.
        var latestByProduct: [String: SubscriptionInfo] = [:]
        for subscription in customerInfo.subscriptions {
            if let existing = latestByProduct[subscription.productID], sortDate(existing) >= sortDate(subscription) {
                continue
            }
            latestByProduct[subscription.productID] = subscription
        }

        var rows: [Row] = latestByProduct.values.map { subscription in
            let entitlementIDs = customerInfo.entitlements.values
                .filter { $0.productID == subscription.productID }
                .map(\.identifier)
                .sorted()
            let active = isActive(subscription.status)
            let statusText = strings.string("status.\(subscription.status.rawValue)")
            let dateText = subscriptionDateText(subscription, active: active, strings: strings, format: format)
            let storeText = storeName(identifier: subscription.storeIdentifier, strings: strings)
            var badges: [String] = []
            if subscription.isTestStore {
                badges.append(strings.string("badge.test"))
            } else if subscription.isSandbox {
                badges.append(strings.string("badge.sandbox"))
            }
            let title = entitlementIDs.isEmpty ? subscription.productID : entitlementIDs.joined(separator: ", ")
            return makeRow(
                id: "subscription/\(subscription.productID)",
                productID: subscription.productID,
                title: title,
                statusText: statusText,
                status: subscription.status,
                isActive: active,
                dateText: dateText,
                storeText: storeText,
                badges: badges,
                showsRefund: subscription.store == .apple && !subscription.isTestStore && active
            )
        }

        // Aboneliği olmayan etkin haklar (ömür boyu, promosyonel vb.).
        let subscribedProducts = Set(latestByProduct.keys)
        let extraEntitlements = customerInfo.entitlements.values
            .filter { $0.isActive && !subscribedProducts.contains($0.productID) }
            .sorted { $0.identifier < $1.identifier }
        for entitlement in extraEntitlements {
            let dateText = entitlement.expiresAt.map {
                strings.string(entitlement.willRenew ? "date.renews" : "date.expires", replacing: ["date": format($0)])
            }
            var badges: [String] = []
            if entitlement.isSandbox { badges.append(strings.string("badge.sandbox")) }
            rows.append(makeRow(
                id: "entitlement/\(entitlement.identifier)",
                productID: entitlement.productID,
                title: entitlement.identifier,
                statusText: strings.string(entitlement.expiresAt == nil ? "status.lifetime" : "status.active"),
                status: nil,
                isActive: true,
                dateText: dateText,
                storeText: storeName(identifier: entitlement.store.rawValue, strings: strings),
                badges: badges,
                showsRefund: entitlement.store == .apple && entitlement.expiresAt == nil
            ))
        }

        // Etkinler önce; kendi içinde kimliğe göre (kararlı sıra).
        return rows.sorted { lhs, rhs in
            if lhs.isActive != rhs.isActive { return lhs.isActive }
            return lhs.id < rhs.id
        }
    }

    private static func makeRow(
        id: String,
        productID: String,
        title: String,
        statusText: String,
        status: SubscriptionStatus?,
        isActive: Bool,
        dateText: String?,
        storeText: String,
        badges: [String],
        showsRefund: Bool
    ) -> Row {
        let subtitle = title == productID ? nil : productID
        let label = ([title, statusText, dateText, storeText] + badges).compactMap { $0 }.joined(separator: ", ")
        return Row(
            id: id,
            productID: productID,
            title: title,
            subtitle: subtitle,
            statusText: statusText,
            status: status,
            isActive: isActive,
            dateText: dateText,
            storeText: storeText,
            badges: badges,
            showsRefund: showsRefund,
            accessibilityLabel: label
        )
    }

    private static func sortDate(_ subscription: SubscriptionInfo) -> Date {
        subscription.expiresAt ?? subscription.purchasedAt ?? .distantPast
    }

    private static func subscriptionDateText(
        _ subscription: SubscriptionInfo,
        active: Bool,
        strings: CustomerCenterStrings,
        format: (Date) -> String
    ) -> String? {
        guard let expiresAt = subscription.expiresAt else { return nil }
        let key: String
        if active {
            key = subscription.willRenew ? "date.renews" : "date.expires"
        } else if subscription.status == .paused {
            key = "date.expires"
        } else {
            key = "date.expired"
        }
        return strings.string(key, replacing: ["date": format(expiresAt)])
    }

    private static func storeName(identifier: String, strings: CustomerCenterStrings) -> String {
        switch identifier {
        case "apple", "google", "amazon", "stripe", "paddle", "iyzico", "test": return strings.string("store.\(identifier)")
        default: return strings.string("store.unknown")
        }
    }

    // MARK: - Destek

    /// E-posta verilmişse konu satırında `appUserID` olan `mailto:` adresi, değilse destek adresi.
    static func supportURL(options: CustomerCenterOptions, appUserID: String, strings: CustomerCenterStrings) -> URL? {
        if let email = options.supportEmail?.trimmingCharacters(in: .whitespacesAndNewlines), !email.isEmpty {
            var components = URLComponents()
            components.scheme = "mailto"
            components.path = email
            components.queryItems = [
                URLQueryItem(name: "subject", value: strings.string("support.subject", replacing: ["appUserId": appUserID])),
            ]
            if let url = components.url { return url }
        }
        return options.supportURL
    }
}
