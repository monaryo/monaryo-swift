import Foundation
@testable import MonaryoSwift

// MARK: - Paywall test verileri

enum PaywallFixtures {
    /// `contracts/examples/paywall-v1.example.json` dosyasının birebir kopyası.
    static let exampleDocumentJSON = #"""
    {
      "schemaVersion": 1,
      "defaultLocale": "tr",
      "closeButton": true,
      "theme": {
        "light": {
          "background": "#FFFFFF",
          "surface": "#F3F5F9",
          "text": "#0B1220",
          "secondaryText": "#5B6474",
          "accent": "#4268EA",
          "onAccent": "#FFFFFF",
          "border": "#D9DEE7"
        },
        "dark": {
          "background": "#0B1220",
          "surface": "#162033",
          "text": "#F5F7FB",
          "secondaryText": "#A3ADBF",
          "accent": "#6B8BFF",
          "onAccent": "#0B1220",
          "border": "#2A3650"
        },
        "cornerRadius": 12
      },
      "components": [
        { "type": "image", "url": "https://cdn.monaryo.com/paywall/hero.png", "aspectRatio": 1.78, "fit": "cover", "altKey": "heroAlt" },
        { "type": "title", "textKey": "title" },
        { "type": "subtitle", "textKey": "subtitle" },
        {
          "type": "features",
          "items": [
            { "icon": "check", "titleKey": "f1", "bodyKey": "f1Body" },
            { "icon": "cloud", "titleKey": "f2" },
            { "icon": "shield", "titleKey": "f3" }
          ]
        },
        {
          "type": "packages",
          "packageIds": ["$annual", "$monthly"],
          "defaultPackageId": "$annual",
          "style": "list",
          "showPricePerMonth": true,
          "badges": { "$annual": "badgeBestValue" }
        },
        { "type": "cta", "textKey": "cta", "trialTextKey": "ctaTrial" },
        {
          "type": "legal",
          "termsUrl": "https://monaryo.com/legal/terms",
          "privacyUrl": "https://monaryo.com/legal/privacy",
          "restore": true,
          "footnoteKey": "footnote"
        }
      ],
      "strings": {
        "tr": {
          "heroAlt": "Premium özelliklerini gösteren görsel",
          "title": "Premium'a geç",
          "subtitle": "Tüm özelliklerin kilidini aç, istediğin zaman iptal et.",
          "f1": "Sınırsız proje",
          "f1Body": "Projelerini sınır olmadan oluştur.",
          "f2": "Bulut yedekleme",
          "f3": "Reklamsız deneyim",
          "badgeBestValue": "En avantajlı",
          "cta": "{{price}} / {{period}} ile devam et",
          "ctaTrial": "{{trialDays}} gün ücretsiz dene",
          "footnote": "Abonelik, dönem bitiminden en az 24 saat önce iptal edilmezse otomatik yenilenir.",
          "legal.terms": "Kullanım Koşulları",
          "legal.privacy": "Gizlilik Politikası",
          "legal.restore": "Satın alımları geri yükle",
          "close": "Kapat"
        },
        "en": {
          "heroAlt": "Image showing Premium features",
          "title": "Go Premium",
          "subtitle": "Unlock every feature, cancel anytime.",
          "f1": "Unlimited projects",
          "f1Body": "Create projects without limits.",
          "f2": "Cloud backup",
          "f3": "Ad-free experience",
          "badgeBestValue": "Best value",
          "cta": "Continue for {{price}} / {{period}}",
          "ctaTrial": "Start {{trialDays}}-day free trial",
          "footnote": "Subscription renews automatically unless cancelled at least 24 hours before the end of the period.",
          "legal.terms": "Terms of Use",
          "legal.privacy": "Privacy Policy",
          "legal.restore": "Restore purchases",
          "close": "Close"
        },
        "ar": {
          "title": "انتقل إلى بريميوم",
          "subtitle": "افتح جميع الميزات وألغِ في أي وقت.",
          "f1": "مشاريع غير محدودة",
          "f2": "نسخ احتياطي سحابي",
          "f3": "تجربة بلا إعلانات",
          "badgeBestValue": "أفضل قيمة",
          "cta": "تابع مقابل {{price}} / {{period}}",
          "ctaTrial": "ابدأ تجربة مجانية لمدة {{trialDays}} أيام",
          "legal.terms": "شروط الاستخدام",
          "legal.privacy": "سياسة الخصوصية",
          "legal.restore": "استعادة المشتريات",
          "close": "إغلاق"
        }
      }
    }
    """#

    /// Örnek belgenin `schemaVersion` değeri değiştirilmiş kopyası.
    static func documentJSON(schemaVersion: Int) -> String {
        exampleDocumentJSON.replacingOccurrences(of: #""schemaVersion": 1"#, with: #""schemaVersion": \#(schemaVersion)"#)
    }

    /// Sözleşme 3.4.1 biçiminde, paywall ve deney alanları olan `/offerings` yanıtı.
    static func offeringsJSON(document: String = exampleDocumentJSON, experiment: Bool = true) -> String {
        let experimentFields = experiment ? #", "experimentId": "5f0c", "variant": "b""# : ""
        let topLevel = experiment ? #", "experiment": { "id": "5f0c", "variant": "b" }"# : ""
        return """
        {
          "currentOfferingId": "default",
          "offerings": [
            {
              "identifier": "default",
              "description": "Standart teklif",
              "metadata": {},
              "packages": [
                { "identifier": "$annual", "platformProductIds": { "apple": "com.acme.premium.annual", "google": "premium_annual:annual-base" } },
                { "identifier": "$monthly", "platformProductIds": { "apple": "com.acme.premium.monthly", "google": "premium_monthly:monthly-base" } }
              ],
              "paywall": { "id": "default", "version": 3\(experimentFields), "document": \(document) }
            }
          ]\(topLevel)
        }
        """
    }

    /// Yıllık (1 haftalık ücretsiz denemeli) ve aylık (denemesiz) Türk lirası ürünleri.
    static let annualProduct = StoreProduct(
        productIdentifier: "com.acme.premium.annual",
        localizedTitle: "Premium Yıllık",
        localizedDescription: "Bir yıl premium",
        price: Decimal(string: "479.88")!,
        localizedPriceString: "₺479,88",
        currencyCode: "TRY",
        subscriptionPeriod: SubscriptionPeriodInfo(value: 1, unit: .year),
        introductoryOffer: IntroductoryOfferInfo(
            paymentMode: .freeTrial,
            period: SubscriptionPeriodInfo(value: 1, unit: .week),
            localizedPriceString: "₺0,00"
        ),
        priceLocale: Locale(identifier: "tr_TR")
    )

    static let monthlyProduct = StoreProduct(
        productIdentifier: "com.acme.premium.monthly",
        localizedTitle: "Premium Aylık",
        localizedDescription: "Bir ay premium",
        price: Decimal(string: "59.99")!,
        localizedPriceString: "₺59,99",
        currencyCode: "TRY",
        subscriptionPeriod: SubscriptionPeriodInfo(value: 1, unit: .month),
        priceLocale: Locale(identifier: "tr_TR")
    )

    static let products = [annualProduct, monthlyProduct]

    /// Örnek belgeyle paywall bilgisi.
    static func paywallInfo(document: String = exampleDocumentJSON) throws -> PaywallInfo {
        let raw = try JSONDecoder().decode(JSONValue.self, from: Data(document.utf8))
        return PaywallInfo(id: "default", version: 3, experimentId: "5f0c", variant: "b", rawDocument: raw)
    }

    /// Verilen ürünlerle eşleşmiş paketlerden ve örnek paywall'dan oluşan teklif.
    static func offering(products: [StoreProduct] = products, document: String = exampleDocumentJSON) throws -> Offering {
        let ids = ["com.acme.premium.annual": "$annual", "com.acme.premium.monthly": "$monthly"]
        let packages = products.compactMap { product in
            ids[product.productIdentifier].map {
                Package(identifier: $0, offeringIdentifier: "default", storeProduct: product)
            }
        }
        return Offering(
            identifier: "default",
            serverDescription: "Standart teklif",
            metadata: [:],
            availablePackages: packages,
            paywall: try paywallInfo(document: document)
        )
    }
}
