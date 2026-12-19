import Foundation
import Testing
@testable import MonaryoSwift

enum CustomerCenterFixtures {
    static let mixedJSON = #"""
    { "subscriber": {
      "appUserId": "user_42", "originalAppUserId": "user_42", "requestedAt": "2026-12-12T09:30:00Z",
      "managementUrl": null,
      "entitlements": {
        "premium": { "identifier": "premium", "isActive": true, "productId": "com.acme.premium.annual", "store": "apple",
                     "periodType": "normal", "expiresAt": "2027-12-01T10:05:00Z", "willRenew": true, "isSandbox": true },
        "lifetime": { "identifier": "lifetime", "isActive": true, "productId": "com.acme.lifetime", "store": "apple",
                      "periodType": "normal", "expiresAt": null, "willRenew": false, "isSandbox": false }
      },
      "subscriptions": [
        { "productId": "com.acme.premium.annual", "store": "apple", "status": "active", "periodType": "normal",
          "purchasedAt": "2026-12-01T10:05:00Z", "expiresAt": "2027-12-01T10:05:00Z", "willRenew": true, "isSandbox": true },
        { "productId": "com.acme.premium.annual", "store": "apple", "status": "expired", "periodType": "normal",
          "purchasedAt": "2025-12-01T10:05:00Z", "expiresAt": "2026-12-01T10:05:00Z", "willRenew": false, "isSandbox": true },
        { "productId": "pro_monthly", "store": "test", "status": "in_grace_period", "periodType": "normal",
          "purchasedAt": "2026-11-12T10:05:00Z", "expiresAt": "2026-12-12T10:05:00Z", "willRenew": false, "isSandbox": true },
        { "productId": "old_weekly", "store": "google", "status": "expired", "periodType": "normal",
          "purchasedAt": "2026-01-01T10:05:00Z", "expiresAt": "2026-01-08T10:05:00Z", "willRenew": false, "isSandbox": false }
      ],
      "nonSubscriptions": [] } }
    """#

    static func info(_ json: String = mixedJSON) throws -> CustomerInfo {
        try MonaryoCoding.makeAPIDecoder().decode(SubscriberResponse.self, from: Data(json.utf8)).subscriber
    }

    static func model(
        _ info: CustomerInfo,
        language: String = "tr",
        options: CustomerCenterOptions = CustomerCenterOptions(),
        supportsAppStoreManagement: Bool = true
    ) -> CustomerCenterRenderModel {
        CustomerCenterRenderModel(
            customerInfo: info,
            appUserID: "user_42",
            options: options,
            strings: CustomerCenterStrings(localeOverride: nil, preferredLanguage: language, overrides: options.strings),
            dateLocale: Locale(identifier: language == "tr" ? "tr_TR" : "en_US"),
            timeZone: TimeZone(identifier: "UTC")!,
            supportsAppStoreManagement: supportsAppStoreManagement
        )
    }
}

@Suite("Customer Center render modeli")
struct CustomerCenterRenderModelTests {
    @Test("Android'de Amazon'dan alınmış abonelik iOS'ta kendi mağaza adıyla görünür; App Store yönetimi önerilmez")
    func amazonSubscription() throws {
        let info = try CustomerCenterFixtures.info(#"""
        { "subscriber": { "appUserId": "user_42", "originalAppUserId": "user_42", "requestedAt": "2026-12-12T09:30:00Z",
          "managementUrl": null, "entitlements": {}, "nonSubscriptions": [],
          "subscriptions": [{ "productId": "premium_monthly", "store": "amazon", "status": "active", "periodType": "normal",
            "purchasedAt": "2026-12-01T10:05:00Z", "expiresAt": "2027-01-01T10:05:00Z", "willRenew": true, "isSandbox": false }] } }
        """#)
        #expect(info.subscriptions.first?.store == .amazon)
        #expect(Store.amazon.isWeb == false)
        let model = CustomerCenterFixtures.model(info)
        #expect(model.rows.first?.storeText == "Amazon Appstore")
        #expect(model.actions.map(\.id) == ["restore"])
    }

    @Test("Web aboneliği: mağaza adı Web; yönetim adresi yoksa açıklama, varsa yönetim düğmesi", arguments: ["stripe", "paddle", "iyzico"])
    func webSubscription(store: String) throws {
        func json(_ managementUrl: String) -> String {
            #"""
            { "subscriber": { "appUserId": "user_42", "originalAppUserId": "user_42", "requestedAt": "2026-12-12T09:30:00Z",
              "managementUrl": \#(managementUrl), "entitlements": {}, "nonSubscriptions": [],
              "subscriptions": [{ "productId": "premium_monthly", "store": "\#(store)", "status": "active", "periodType": "normal",
                "purchasedAt": "2026-12-01T10:05:00Z", "expiresAt": "2027-01-01T10:05:00Z", "willRenew": true, "isSandbox": false }] } }
            """#
        }
        for language in ["tr", "en"] {
            let model = CustomerCenterFixtures.model(try CustomerCenterFixtures.info(json("null")), language: language)
            #expect(model.rows.first?.storeText == "Web")
            #expect(model.rows.first?.showsRefund == false)
            #expect(model.actions.map(\.id) == ["restore"])
            #expect(model.webManagementNotice == (language == "tr" ? CustomerCenterStrings.turkish : CustomerCenterStrings.english)["manage.web_notice"])
        }
        let managed = CustomerCenterFixtures.model(try CustomerCenterFixtures.info(json(#""https://billing.acme.com""#)))
        #expect(managed.actions.map(\.id) == ["manage", "restore"])
        #expect(managed.webManagementNotice == nil)
        #expect(CustomerCenterFixtures.model(try CustomerCenterFixtures.info()).webManagementNotice == nil)
    }

    @Test("Satırlar: ürün başına en güncel kayıt, etkinler önce, durum/tarih/mağaza/rozet Türkçe")
    func turkishRows() throws {
        let model = CustomerCenterFixtures.model(try CustomerCenterFixtures.info())
        #expect(model.title == "Abonelikler")
        #expect(model.rows.map(\.id) == [
            "entitlement/lifetime",
            "subscription/com.acme.premium.annual",
            "subscription/pro_monthly",
            "subscription/old_weekly",
        ])
        #expect(!model.showsEmptyState)

        let annual = try #require(model.rows.first { $0.productID == "com.acme.premium.annual" })
        #expect(annual.title == "premium")
        #expect(annual.subtitle == "com.acme.premium.annual")
        #expect(annual.statusText == "Etkin")
        #expect(annual.isActive)
        #expect(annual.dateText == "1 Aralık 2027 tarihinde yenilenir")
        #expect(annual.storeText == "App Store")
        #expect(annual.badges == ["Sandbox"])
        #expect(annual.showsRefund)
        #expect(annual.accessibilityLabel == "premium, Etkin, 1 Aralık 2027 tarihinde yenilenir, App Store, Sandbox")

        let test = try #require(model.rows.first { $0.productID == "pro_monthly" })
        #expect(test.statusText == "Ödeme sorunu (ek süre)")
        #expect(test.isActive)
        #expect(test.storeText == "Test Store")
        #expect(test.badges == ["Test"])
        #expect(test.dateText == "12 Aralık 2026 tarihinde sona erer")
        #expect(!test.showsRefund)

        let expired = try #require(model.rows.first { $0.productID == "old_weekly" })
        #expect(expired.statusText == "Sona erdi")
        #expect(!expired.isActive)
        #expect(expired.dateText == "8 Ocak 2026 tarihinde sona erdi")
        #expect(expired.storeText == "Google Play")
        #expect(!expired.showsRefund)

        let lifetime = try #require(model.rows.first { $0.id == "entitlement/lifetime" })
        #expect(lifetime.statusText == "Ömür boyu")
        #expect(lifetime.dateText == nil)
        #expect(lifetime.showsRefund)
    }

    @Test("İngilizce metinler ve eylemler: App Store yönetimi, geri yükleme")
    func englishActions() throws {
        let model = CustomerCenterFixtures.model(try CustomerCenterFixtures.info(), language: "en-GB")
        #expect(model.title == "Subscriptions")
        #expect(model.rows.first { $0.productID == "old_weekly" }?.statusText == "Expired")
        #expect(model.actions.map(\.title) == ["Manage subscription", "Restore purchases"])
        #expect(model.actions.first?.kind == .manageSubscriptions(useAppStoreSheet: true, fallbackURL: nil))
    }

    @Test("Etkin abonelik yoksa boş durum; yönetim eylemi gizlenir")
    func emptyState() throws {
        let info = try CustomerCenterFixtures.info(Fixtures.subscriber(appUserID: "user_42"))
        let model = CustomerCenterFixtures.model(info)
        #expect(model.rows.isEmpty)
        #expect(model.showsEmptyState)
        #expect(model.emptyTitle == "Etkin aboneliğiniz yok")
        #expect(model.actions.map(\.id) == ["restore"])
    }

    @Test("managementUrl varsa macOS'ta yönetim adrese düşer; Google aboneliği Play adresine")
    func manageFallbacks() throws {
        let withURL = try CustomerCenterFixtures.info(Fixtures.subscriberJSON)
        let macModel = CustomerCenterFixtures.model(withURL, supportsAppStoreManagement: false)
        #expect(macModel.actions.first?.kind == .manageSubscriptions(
            useAppStoreSheet: false,
            fallbackURL: URL(string: "https://apps.apple.com/account/subscriptions")
        ))

        let google = try CustomerCenterFixtures.info(#"""
        { "subscriber": { "appUserId": "u", "requestedAt": "2026-12-12T09:30:00Z", "subscriptions": [
          { "productId": "premium_annual", "store": "google", "status": "active", "expiresAt": "2027-01-01T00:00:00Z", "willRenew": true } ] } }
        """#)
        let googleModel = CustomerCenterFixtures.model(google)
        #expect(googleModel.actions.first?.kind == .manageSubscriptions(
            useAppStoreSheet: false,
            fallbackURL: CustomerCenterRenderModel.playSubscriptionsURL
        ))
        #expect(googleModel.rows.first?.showsRefund == false)
    }

    @Test("Destek: e-posta mailto (konuda appUserId), yoksa adres, ikisi de yoksa gizli")
    func supportAction() throws {
        let info = try CustomerCenterFixtures.info()
        let email = CustomerCenterFixtures.model(info, options: CustomerCenterOptions(
            supportEmail: "destek@ornek.com",
            supportURL: URL(string: "https://ornek.com/destek")
        ))
        guard case .contactSupport(let mailURL)? = email.actions.last?.kind else {
            Issue.record("Destek eylemi bekleniyordu")
            return
        }
        #expect(mailURL.scheme == "mailto")
        #expect(mailURL.absoluteString.hasPrefix("mailto:destek@ornek.com?subject="))
        let subject = URLComponents(url: mailURL, resolvingAgainstBaseURL: false)?.queryItems?.first?.value
        #expect(subject == "Destek talebi (user_42)")
        #expect(email.actions.last?.title == "Destekle iletişime geç")

        let web = CustomerCenterFixtures.model(info, options: CustomerCenterOptions(supportURL: URL(string: "https://ornek.com/destek")))
        #expect(web.actions.last?.kind == .contactSupport(URL(string: "https://ornek.com/destek")!))

        let none = CustomerCenterFixtures.model(info)
        #expect(!none.actions.contains { $0.id == "support" })
    }

    @Test("Dil seçimi: bölge eki atılır, eski kodlar eşlenir, bilinmeyen dil İngilizceye düşer; geçersiz kılma")
    func languageSelection() {
        #expect(CustomerCenterStrings.resolveLanguage("tr-TR") == "tr")
        #expect(CustomerCenterStrings.resolveLanguage("tr_TR") == "tr")
        #expect(CustomerCenterStrings.supportedLanguages.count == 30)
        for language in CustomerCenterStrings.supportedLanguages {
            #expect(CustomerCenterStrings.resolveLanguage(language) == language)
        }
        let expected = [
            "de-DE": "de", "pt-BR": "pt", "pt-PT": "pt", "zh-Hans-CN": "zh", "zh-Hant": "zh",
            "nb-NO": "nb", "no": "nb", "nn-NO": "nb", "iw": "he", "he-IL": "he", "in": "id", "sw-KE": "en", "": "en",
        ]
        for (tag, language) in expected {
            #expect(CustomerCenterStrings.resolveLanguage(tag) == language, "\(tag)")
        }
        #expect(CustomerCenterStrings.resolveLanguage(nil) == "en")
        let overridden = CustomerCenterStrings(localeOverride: "en", preferredLanguage: "tr-TR", overrides: ["title": "Hesabım"])
        #expect(overridden.language == "en")
        #expect(overridden.string("title") == "Hesabım")
        #expect(overridden.string("action.restore") == "Restore purchases")
    }

    @Test("Yazı yönü metnin dilini izler; desteklenmeyen dilde uygulamanın yönü korunur")
    func layoutDirection() {
        func direction(_ tag: String) -> Bool? {
            CustomerCenterStrings(localeOverride: nil, preferredLanguage: tag, overrides: [:]).isRightToLeft
        }
        #expect(direction("ar-EG") == true)
        #expect(direction("iw") == true)
        #expect(direction("de") == false)
        #expect(direction("fa") == nil)
    }

    @Test("Tarih biçimi cihaz aynı dildeyse cihazın, değilse metinlerin yerel ayarındadır")
    func dateLocale() {
        let german = CustomerCenterStrings(localeOverride: "de", preferredLanguage: nil, overrides: [:])
        #expect(german.dateLocale(current: Locale(identifier: "de_AT")).identifier == "de_AT")
        #expect(german.dateLocale(current: Locale(identifier: "en_US")).identifier == "de")
    }

    @Test("Bütün dillerde aynı anahtarlar, dolu metin ve aynı yer tutucular vardır")
    func stringTablesMatch() {
        func placeholders(_ text: String) -> [String] {
            text.components(separatedBy: "{{").dropFirst().compactMap { $0.components(separatedBy: "}}").first }.sorted()
        }
        let english = CustomerCenterStrings.english
        for language in CustomerCenterStrings.supportedLanguages {
            let table = CustomerCenterStrings.table(for: language)
            #expect(Set(table.keys) == Set(english.keys), "\(language)")
            #expect(language == "en" || table["action.cancel"] != english["action.cancel"], "\(language)")
            for (key, text) in table {
                #expect(!text.trimmingCharacters(in: .whitespaces).isEmpty, "\(language).\(key)")
                #expect(placeholders(text) == placeholders(english[key] ?? ""), "\(language).\(key)")
            }
        }
        #expect(CustomerCenterOptions.stringKeys.contains("action.refund"))
        for status in ["active", "in_grace_period", "in_billing_retry", "paused", "expired", "revoked", "unknown"] {
            #expect(CustomerCenterStrings.english["status.\(status)"] != nil)
        }
    }
}

@Suite("Customer Center görünüm modeli")
@MainActor
struct CustomerCenterViewModelTests {
    final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [String] = []
        func append(_ item: String) { lock.lock(); items.append(item); lock.unlock() }
        var events: [String] { lock.lock(); defer { lock.unlock() }; return items }
    }

    private func makeViewModel(
        info: Result<CustomerInfo, MonaryoError>,
        restore: Result<CustomerInfo, MonaryoError>? = nil,
        transactionID: UInt64? = 77,
        refund: Result<Bool, MonaryoError> = .success(true),
        manageShown: Bool = true,
        recorder: Recorder = Recorder()
    ) -> CustomerCenterViewModel {
        let actions = CustomerCenterActions(
            customerInfo: { force in recorder.append("info force=\(force)"); return try info.get() },
            restore: { recorder.append("restore"); return try (restore ?? info).get() },
            appUserID: { "user_42" },
            latestTransactionID: { recorder.append("latest \($0)"); return transactionID },
            showManageSubscriptions: { recorder.append("manage"); return manageShown },
            beginRefundRequest: { recorder.append("refund \($0)"); return try refund.get() }
        )
        return CustomerCenterViewModel(
            options: CustomerCenterOptions(),
            preferredLanguage: "tr-TR",
            actions: actions,
            dateLocale: Locale(identifier: "tr_TR"),
            timeZone: TimeZone(identifier: "UTC")!,
            supportsAppStoreManagement: true
        )
    }

    @Test("Yükleme başarılıysa model, hata olursa yeniden denenebilir hata durumu")
    func loadStates() async throws {
        let viewModel = makeViewModel(info: .success(try CustomerCenterFixtures.info()))
        #expect(viewModel.state == .loading)
        await viewModel.load()
        #expect(viewModel.model?.rows.count == 4)

        let failing = makeViewModel(info: .failure(.network(URLError(.notConnectedToInternet))))
        await failing.load()
        guard case .failed(let message) = failing.state else {
            Issue.record("Hata durumu bekleniyordu")
            return
        }
        #expect(message == "Bağlantınızı kontrol edip yeniden deneyin.")
    }

    @Test("Geri yükleme sonucu iletiyle bildirilir")
    func restoreMessages() async throws {
        let active = try CustomerCenterFixtures.info()
        let empty = try CustomerCenterFixtures.info(Fixtures.subscriber(appUserID: "user_42"))

        let success = makeViewModel(info: .success(empty), restore: .success(active))
        await success.load()
        #expect(await success.restore() != nil)
        #expect(success.message == "Satın alımlarınız geri yüklendi.")
        #expect(success.model?.showsEmptyState == false)

        let none = makeViewModel(info: .success(empty))
        #expect(await none.restore() != nil)
        #expect(none.message == "Geri yüklenecek satın alım bulunamadı.")

        let failed = makeViewModel(info: .success(empty), restore: .failure(.network(URLError(.timedOut))))
        #expect(await failed.restore() == nil)
        #expect(failed.message == "Satın alımlar geri yüklenemedi. Lütfen yeniden deneyin.")
    }

    @Test("İade isteği ürünün son işlemiyle açılır; işlem yoksa açıklama gösterilir")
    func refund() async throws {
        let recorder = Recorder()
        let viewModel = makeViewModel(info: .success(try CustomerCenterFixtures.info()), recorder: recorder)
        await viewModel.requestRefund(productID: "com.acme.premium.annual")
        #expect(recorder.events == ["latest com.acme.premium.annual", "refund 77"])
        #expect(viewModel.message == "İade isteğiniz Apple'a iletildi.")

        let missing = makeViewModel(info: .success(try CustomerCenterFixtures.info()), transactionID: nil)
        await missing.requestRefund(productID: "com.acme.premium.annual")
        #expect(missing.message == "Bu satın alım için App Store işlemi bulunamadı.")

        let cancelled = makeViewModel(info: .success(try CustomerCenterFixtures.info()), refund: .success(false))
        await cancelled.requestRefund(productID: "com.acme.premium.annual")
        #expect(cancelled.message == nil)
    }

    @Test("Yönetim: App Store ekranı gösterilince bilgi yenilenir; gösterilemezse adres döner")
    func manage() async throws {
        let recorder = Recorder()
        let viewModel = makeViewModel(info: .success(try CustomerCenterFixtures.info()), recorder: recorder)
        let url = await viewModel.manageSubscriptions(useAppStoreSheet: true, fallbackURL: nil)
        #expect(url == nil)
        #expect(recorder.events == ["manage", "info force=true"])

        let fallback = URL(string: "https://apps.apple.com/account/subscriptions")!
        let notShown = makeViewModel(info: .success(try CustomerCenterFixtures.info()), manageShown: false)
        #expect(await notShown.manageSubscriptions(useAppStoreSheet: true, fallbackURL: fallback) == fallback)

        let nothing = makeViewModel(info: .success(try CustomerCenterFixtures.info()), manageShown: false)
        #expect(await nothing.manageSubscriptions(useAppStoreSheet: true, fallbackURL: nil) == nil)
        #expect(nothing.message == "Abonelik yönetimi sayfası açılamadı.")
    }
}
