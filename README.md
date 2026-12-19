# MonaryoSwift

English: [README.en.md](README.en.md)

Monaryo abonelik ve uygulama içi satın alma altyapısının iOS ve macOS SDK'sı. StoreKit 2 üzerine kuruludur, dış bağımlılığı yoktur ve Swift 6 strict concurrency ile uyarısız derlenir.

- Platformlar: iOS 15+, macOS 12+
- Swift 6.0+ (Xcode 16+)
- Sözleşme: `contracts/sdk-v1.md`
- Sürüm: 1.4.2 (değişiklikler ve geçiş notları: [CHANGELOG.md](CHANGELOG.md)).

## Kurulum (Swift Package Manager)

### Xcode

1. **File → Add Package Dependencies…** menüsünü açın.
2. Paket deposunun adresini girin ve `MonaryoSwift` ürününü uygulama hedefinize ekleyin.

### Package.swift

```swift
dependencies: [
    .package(url: "<MonaryoSwift deposunun adresi>", from: "1.4.2"),
],
targets: [
    .target(
        name: "Uygulamam",
        dependencies: [.product(name: "MonaryoSwift", package: "MonaryoSwift")]
    ),
]
```

Monorepo içinde yerel olarak kullanmak için `.package(path: "../sdks/swift")` da yazılabilir.

## Yapılandırma

Uygulama açılır açılmaz, bir kez yapılandırın. Yalnız **herkese açık** (`mpk_`) anahtarı kullanın; gizli anahtar (`msk_`) uygulamaya gömülemez ve SDK onu reddeder.

```swift
import MonaryoSwift
import SwiftUI

@main
struct UygulamamApp: App {
    init() {
        do {
            try Monaryo.configure(apiKey: "mpk_live_xxxxxxxx")
        } catch {
            assertionFailure("Monaryo yapılandırılamadı: \(error)")
        }
    }

    var body: some Scene {
        WindowGroup { ContentView() }
    }
}
```

Parametreler:

| Parametre | Açıklama |
|---|---|
| `apiKey` | Herkese açık anahtar (`mpk_`). Ortamı (sandbox/production) anahtar belirler. |
| `appUserID` | İsteğe bağlı. Kendi kullanıcı kimliğiniz (1–128 karakter, `A-Z a-z 0-9 . _ : @ -`). Verilmezse cihazda kalıcı saklanan `$anon:<uuid>` kimliği kullanılır. |
| `baseURL` | İsteğe bağlı. Varsayılan `https://api.monaryo.com`. Yerel geliştirmede `http://localhost:8080`. |
| `entitlementVerification` | İsteğe bağlı (1.1.0). Yanıt imzası doğrulama kipi: `.disabled`, `.informational` (varsayılan), `.enforced`. Bkz. [İmzalı yanıt doğrulama](#imzalı-yanıt-doğrulama). |
| `signingPublicKeys` | İsteğe bağlı (1.1.0). Uygulamaya gömülü Ed25519 açık anahtarları (32 bayt, standart base64). Verilmezse anahtar `GET /sdk/v1/keys` ile alınıp cihazda saklanır. |
| `offlinePurchaseAccess` | İsteğe bağlı. Sunucuya ulaşılamazken geçici hak. Verilmezse `.informational` kipinde açık, `.enforced` kipinde kapalıdır. |
| `useTestStore` | İsteğe bağlı (1.1.0). `true` ise gerçek mağaza çağrılmaz; satın almalar Monaryo Test Store'una yazılır. Bkz. [Test Store](#test-store). |
| `purchaseIntentHandler` | İsteğe bağlı (1.4.0). App Store'dan başlatılan satın almayı erteleyebilmeniz için çağrılır. Bkz. [App Store'dan başlatılan satın alma](#app-storedan-başlatılan-satın-alma). |

`configure` çağrıldıktan sonra SDK'ya `Monaryo.shared` ile erişilir. `configure` çağrılmadan `Monaryo.shared` kullanmak programlama hatasıdır; emin değilseniz `Monaryo.isConfigured` ile kontrol edin.

## Örnek kullanım

### Hakları kontrol etme

```swift
let info = try await Monaryo.shared.customerInfo()
if info.isEntitlementActive("premium") {
    // Premium içeriği aç
}
```

Son başarılı yanıt cihazda önbelleğe alınır. Önbellek 5 dakikadan tazeyse ağa çıkılmaz; ağ ya da sunucu geçici olarak erişilemezse önbellekteki son değer döner. Sunucudan taze bilgi almak için `customerInfo(forceRefresh: true)` kullanın.

### Değişiklikleri dinleme

```swift
Task {
    for await info in Monaryo.shared.customerInfoStream {
        isPremium = info.isEntitlementActive("premium")
    }
}
```

Akış, bilinen son değeri hemen iletir; ardından içerik her değiştiğinde (satın alma, geri yükleme, yenileme, giriş/çıkış) yeni değer üretir.

### Satış ekranı

```swift
let offerings = try await Monaryo.shared.offerings()
if let offering = offerings.current {
    for package in offering.availablePackages {
        print(package.identifier, package.storeProduct.localizedTitle, package.localizedPriceString)
    }
}
```

Fiyatlar StoreKit'ten yerel olarak alınır (`Package.product` StoreKit 2 `Product` değeridir). App Store'da bulunamayan paketler listede yer almaz.

### Yerel paywall

Konsolda tasarlanıp yayınlanan paywall, teklifin `paywall` alanıyla gelir ve SwiftUI bileşenleriyle yerel olarak çizilir (web görünümü kullanılmaz).

```swift
struct PremiumKapisi: View {
    @State private var offering: Offering?
    @State private var paywallAcik = false

    var body: some View {
        Button("Premium'a geç") { paywallAcik = true }
            .task { offering = try? await Monaryo.shared.offerings().current }
            .sheet(isPresented: $paywallAcik) {
                if let offering {
                    PaywallView(
                        offering: offering,
                        onPurchaseCompleted: { info in
                            paywallAcik = !info.isEntitlementActive("premium")
                        },
                        onRestoreCompleted: { info in
                            if info.isEntitlementActive("premium") { paywallAcik = false }
                        },
                        onDismiss: { paywallAcik = false }
                    )
                }
            }
    }
}
```

UIKit:

```swift
let controller = PaywallViewController(offering: offering)
present(controller, animated: true)
```

- Göstermeden önce `try offering.validatePaywall()` ile paywall'un çizilebildiğini denetleyin. Teklifte paywall yoksa ya da mağazada hiç paket bulunamazsa `MonaryoError.paywallUnavailable`, belgenin `schemaVersion` değeri SDK'nın desteklediğinden büyükse `MonaryoError.unsupportedPaywallSchema` döner; bu durumda kendi satış ekranınızı gösterin. `offering.paywall?.isSupported` hızlı bir kontrol sağlar.
- Fiyat, dönem, aylık karşılık ve deneme süresi StoreKit ürününden yerelleştirilerek `{{price}}`, `{{period}}`, `{{pricePerMonth}}`, `{{trialDays}}`, `{{productName}}` yer tutucularına yerleşir. Ücretsiz deneme yalnız uygun kullanıcıya gösterilir ve CTA o zaman `trialTextKey` metnini kullanır.
- CTA `purchase(package:)`, "Satın alımları geri yükle" `restorePurchases()` akışını çağırır; işlem sürerken düğmeler devre dışı kalır ve ilerleme göstergesi çıkar. Koşullar ve Gizlilik bağlantıları sistem tarayıcısında açılır.
- `onPurchaseCompleted` verilmezse paywall satın almadan sonra kendini kapatır. `onDismiss`, paywall kendini kapattığında çağrılır.
- Yerel ayar cihaz dilinden seçilir (tam etiket → dil → belgenin varsayılanı; eksik metinler varsayılan dilden tamamlanır). Arapça, Farsça, İbranice gibi dillerde düzen sağdan sola çizilir; açık/koyu tema cihaz ayarını izler.
- Erişilebilirlik: metinler Dynamic Type'ı izler, paket seçenekleri seçili durumu VoiceOver'a bildirir, `altKey` olmayan görseller dekoratif sayılır.
- Geri sayım, video, karusel ve plan sekmeleri (1.4.0): süreli sayaç ilk gösterimde başlar, cihazda saklanır ve bitince yeniden başlamaz; belge öyle isterse paketler, satın alma ve olaylar başka bir teklife geçer. Sessiz video kendiliğinden başlar; sesli video, "Hareketi Azalt" ve Düşük Veri Modu kullanıcının dokunmasını bekler, oynatılamayan videonun kapağı kalır. Karusel, kullanıcı dokununca, "Hareketi Azalt" ve VoiceOver açıkken kendiliğinden ilerlemez.
- Görünürlük koşulları (1.4.0): bileşenler denemeye, pakete, sekmeye, platforma (`ios`, `macos`), dile, ülkeye (teklif isteğinde gönderilen), geri sayıma ve özel değişkenlere göre gizlenebilir. Tanınmayan bileşen atlanır, tanınmayan koşul sağlanmamış sayılır.
- Çıkış teklifi (1.4.0): konsolda tanımlandıysa kullanıcı kapatma düğmesiyle satın almadan çıkınca paywall yerinde ikinci ekranla değişir; `onDismiss` o ekran kapanınca çağrılır. Sıklık sınırı cihazda tutulur, ikinci ekranın olayları `exitOffer: true` taşır. Satın alma ya da hak açan geri yüklemeden sonra ve sayfa aşağı kaydırılarak kapatılınca gösterilmez.
- Olaylar: paywall görününce `paywall_impression`, satın almadan kapatılınca `paywall_close`, CTA'ya basılınca `purchase_started` `POST /sdk/v1/events` ile gönderilir. Ağ yoksa olaylar cihazda kuyruğa alınır (en çok 100; dolunca en eskisi düşer) ve ağ gelince aynı kimlikle yeniden gönderilir.
- `offerings()` isteğe cihaz bölgesini (`country`) ve uygulama sürümünü (`appVersion`) ekler; deney ataması bunlara göre yapılır (`offerings.experiment`). Son başarılı yanıt paywall belgesiyle birlikte saklanır; ağ yoksa teklifler ve paywall önbellekten gelir.

Metinlerdeki `{{custom.ad}}` yer tutucularının değerlerini paywall'u göstermeden önce verin; verilmeyende belgenin varsayılan metni yazılır. Değerler düz metindir (en çok 200 karakter), yalnız bellekte tutulur, sunucuya gönderilmez ve `logOut()` ile silinir:

```swift
Monaryo.shared.setPaywallVariables(["firstName": "Ada", "plan": "pro"])
```

Kendi satış ekranınızı çiziyorsanız paywall olaylarını siz bildirin (teklifte paywall yoksa olay üretilmez):

```swift
try await Monaryo.shared.trackPaywallEvent(.impression, offering: offering)
try await Monaryo.shared.trackPaywallEvent(.purchaseStarted, offering: offering, packageID: package.identifier)
try await Monaryo.shared.trackPaywallEvent(.close, offering: offering)
```

### Satın alma

```swift
do {
    let result = try await Monaryo.shared.purchase(package: package)
    if result.customerInfo.isEntitlementActive("premium") {
        // Teşekkürler ekranı
    }
} catch MonaryoError.purchaseCancelled {
    // Kullanıcı vazgeçti; hata göstermeyin
} catch MonaryoError.paymentPending {
    // Onay bekleniyor (ör. Satın Almak İçin Sor)
} catch let error as MonaryoError {
    print(error.code, error.status ?? 0, error.traceId ?? "-")
}
```

SDK, işlemi `POST /sdk/v1/purchases` ile Monaryo'ya doğrulatır ve `Transaction.finish()` çağrısını **yalnız Monaryo 200 döndükten sonra** yapar. Doğrulama başarısız olursa işlem tamamlanmaz; StoreKit onu sonraki açılışta yeniden iletir ve SDK tekrar dener. Her istek işlem kimliğini `Idempotency-Key` olarak gönderdiği için tekrarlar çift kayıt oluşturmaz.

Uygulama açıkken `Transaction.updates` dinlenir; yenilemeler, aile paylaşımı ve uygulama dışında tamamlanan satın almalar otomatik olarak Monaryo'ya bildirilir.

1.4.0 ile:

- **Deneme olayları (sözleşme 3.6.1):** `purchase`, teklifli satın alma, `changeSubscription`, hazır paywall ve `restorePurchases` sonucunu SDK kendisi bildirir: `purchase_completed`, `purchase_cancelled`, `purchase_pending`, `purchase_failed`, `restore_completed`, `restore_failed`. Paketin teklifi, paywall'u, yerleşimi ve deneyi olaya eklenir; `store` alanı `apple`, Test Store'da `test` olur. Olaylar paywall olaylarıyla aynı çevrimdışı kuyruğu kullanır ve satın almanın sonucunu etkilemez. Onay bekleyen ödeme sonradan tamamlanırsa `purchase_completed` ayrıca gönderilir. Gözlemci kipinde olay gönderilmez.
- **Aboneye bağlama (sözleşme 7.6):** Her satın alma, `appUserID`'den türetilen bir `appAccountToken` ile yapılır; uygulama dışında tamamlanan satın almalar (teklif kodu, onay bekleyen ödeme) mağaza bildirimiyle doğru aboneye yazılır. Gözlemci kipinde aynı değeri `Monaryo.appAccountToken(forAppUserID:)` ile alıp kendi satın almanıza verin.
- **Sağlamlık:** `POST /sdk/v1/purchases` geçici ağ hatasında (zaman aşımı, kopan bağlantı) aynı `Idempotency-Key` ile en çok 3 kez denenir. Açılışta `Transaction.unfinished` taranır; önceki oturumda bildirilemeyen işlemler Monaryo'ya gönderilir ve 200'den sonra bitirilir (gözlemci kipinde bitirilmez).

### Satın alımları geri yükleme

```swift
let info = try await Monaryo.shared.restorePurchases()
```

Cihazdaki tüm geçerli işlemler (`Transaction.currentEntitlements`) tek tek Monaryo'ya gönderilir ve güncel `CustomerInfo` döner.

Beklenen satın alma cihazda görünmüyorsa önce App Store ile eşitleyebilirsiniz (1.4.0). `AppStore.sync()` kullanıcıdan App Store hesabının parolasını isteyebildiği için varsayılan kapalıdır; yalnız kullanıcı "geri yükle" düğmesine bastığında kullanın. Kullanıcı parola ekranını kapatırsa `purchaseCancelled` fırlatılır.

```swift
let info = try await Monaryo.shared.restorePurchases(syncWithAppStore: true)
```

### App Store'dan başlatılan satın alma

Kullanıcı App Store ürün sayfasındaki tanıtılan bir uygulama içi ürüne ya da win-back teklifine dokunduğunda StoreKit bir `PurchaseIntent` iletir (iOS 16.4+ / macOS 14.4+; 1.4.0). SDK bunu dinler ve varsayılan olarak satın almayı hemen tamamlar, Monaryo'da doğrular ve `customerInfoStream` ile bildirir; kod yazmanız gerekmez.

Satın almayı uygun bir ana (oturum açıldıktan, karşılama bittikten sonra) ertelemek için:

```swift
try Monaryo.configure(apiKey: "mpk_live_xxxxxxxx", purchaseIntentHandler: { intent in
    await AppState.shared.hold(intent)   // StorePurchaseIntent: productIdentifier, storeProduct
    return .deferPurchase                // .purchaseNow: SDK hemen satın alır
})

// Uygun anda:
let result = try await Monaryo.shared.purchase(intent: intent)
```

Gözlemci kipinde ve Test Store'da SDK bu satın almaları dinlemez. Daha eski sistemlerde `PurchaseIntent` yoktur; orada bu akış çalışmaz.

### Giriş ve çıkış

```swift
// Anonim kullanıcıyı kendi hesabınıza bağlayın
let result = try await Monaryo.shared.logIn("user_42")
print(result.created) // Bu kimlikle yeni abone oluştu mu?

// Çıkış: yeni bir anonim kimlik üretilir
try await Monaryo.shared.logOut()
```

### Web satın alma bağlantısı (kullanma kodu)

Satın alma bağlantısından kimliksiz ödeyen alıcı, ödeme sonuç sayfasında tek kullanımlık bir kod ve uygulamanızı açan bir düğme görür.
Düğmenin adresi kodu `monaryo_code` parametresiyle taşır. Adresi ya da kodu `redeemWebPurchase` ile verin; satın alma o anki kullanıcıya bağlanır:

```swift
// Uygulamayı açan adres (SwiftUI)
.onOpenURL { url in
    guard url.absoluteString.contains("monaryo_code=") else { return }
    Task { try await Monaryo.shared.redeemWebPurchase(url.absoluteString) }
}

// Alıcının elle yazdığı kod
let info = try await Monaryo.shared.redeemWebPurchase("ABCD-EFGH-JKMN-PQRS")
```

- Kod 60 dakika geçerlidir; süresi dolarsa (`redemption_code_expired`) alıcı ödeme sonuç sayfasını yenileyip yeni kod alır.
- Yanlış kod `redemption_code_invalid`, başka bir kullanıcıya bağlanmış satın alma `redemption_code_used`, art arda deneme `rate_limited`
  verir. Kod içermeyen değer istek gönderilmeden `validation_failed` ile reddedilir.
- Aynı kodu aynı kullanıcıyla yeniden göndermek zararsızdır. Giriş yaptırıyorsanız önce `logIn`, sonra `redeemWebPurchase` çağırın.

Ayrıntı: [sözleşme 3.16](https://github.com/monaryo/monaryo/blob/main/contracts/sdk-v1.md).

### Oyun cüzdanı (sanal para)

```swift
let wallet = try await Monaryo.shared.wallet()
for item in wallet.balances { print(item.name, item.balance) }

do {
    let result = try await Monaryo.shared.spendCurrency("gems", amount: 50, reference: "sword_of_dawn")
    print(result.balance) // harcamadan sonraki bakiye
} catch let error as MonaryoError where error.knownCode == .insufficientBalance {
    showGemStore()
} catch let error as MonaryoError {
    pendingKey = error.idempotencyKey // sonuç belirsizse aynı anahtarla yineleyin
}

var page = try await Monaryo.shared.walletTransactions(currency: "gems", limit: 50)
if let cursor = page.nextCursor {
    page = try await Monaryo.shared.walletTransactions(currency: "gems", limit: 50, cursor: cursor)
}
```

- Bakiyeler önbelleğe alınmaz; ağ yoksa hata döner. Satın almadan sonra `wallet()` çağrısını satın alma sonucunda ya da `CustomerInfo` dinleyicisinde yineleyin.
- `spendCurrency` her çağrıda bir `Idempotency-Key` üretir ve `429`/`502`/`503`/`504` ile ağ hatalarındaki otomatik denemelerde aynısını gönderir. Harcama çevrimdışı kuyruğa alınmaz; gösterilecek bakiye yalnız sunucu yanıtıdır.
- Sonuç belirsiz kalırsa aynı girdiyi `MonaryoError.idempotencyKey` ile ve **kimlik değişmeden** yineleyin (anahtar sunucuda abone kimliğine bağlıdır); harcama en çok bir kez uygulanır.
- Tutar 1–1.000.000.000 arası tamsayıdır; geçersiz girdi istek gönderilmeden `validation_failed` ile reddedilir. Sunucu kodları: `insufficient_balance`, `client_spend_disabled`, `currency_not_found`, `idempotency_key_reused`, `balance_limit_exceeded`.
- `reason` açık bir kümedir: `purchase`, `grant`, `spend`, `refund`, `adjustment`, `expire`; bilinmeyen değer ham haliyle korunur. Yanıt imzasının sonucu `verification` alanındadır.
- `Task` iptalinde fırlatılan `CancellationError` anahtar taşımaz; iptal edilebilen akışlarda kendi `idempotencyKey` değerinizi verin.

### Öznitelikler

```swift
let result = try await Monaryo.shared.setAttributes([
    "$email": "ayse@example.com",
    "favorite_team": "Fenerbahçe",
    "plan_hint": nil, // nil siler
])
print(result.updated, result.deleted, result.ignored)

try await Monaryo.shared.setDisplayName("Ayşe")
try await Monaryo.shared.setPushToken(deviceToken)          // $apnsTokens (Data ya da onaltılık metin)
try await Monaryo.shared.setAttConsentStatus(.authorized)   // $attConsentStatus
try await Monaryo.shared.setAttributes(["$refundDataConsent": "true"]) // Apple iade incelemesi için bilgi paylaşma izni
try await Monaryo.shared.setAdvertisingId(idfa)             // $idfa
```

Çağrı o anki kimlik (anonim olabilir) için `POST /sdk/v1/subscribers/{id}/attributes` yapar. Kısayollar: `setEmail`, `setDisplayName`, `setPhoneNumber`, `setPushToken`, `setAttConsentStatus`, `setAdvertisingId`. Rezerve listede olmayan `$` anahtarları (`$ip` dahil; SDK `$ip` göndermez), `^[A-Za-z][A-Za-z0-9_.-]{0,39}$` desenine uymayan anahtarlar, 500 karakteri aşan değerler ve tek çağrıda 50'den fazla (ya da hiç) anahtar istek gönderilmeden `MonaryoError.invalidAttributes(fields:)` (kod `validation_failed`) ile reddedilir.

### Plan değişimi (yükseltme ve düşürme)

```swift
let result = try await Monaryo.shared.changeSubscription(to: annualPackage)
```

Değişimi App Store yönetir: eski ve yeni ürün aynı abonelik grubundaysa yükseltme hemen, düşürme dönem sonunda geçerli
olur; farklı gruplardaysa iki abonelik birlikte sürer. Çağrı `purchase(package:)` ile aynı akışı başlatır; Google Play'deki
değişim kiplerinin burada karşılığı yoktur.

### Gözlemci kipi

Kendi satın alma kodunuzu koruyup Monaryo'yu yalnız kayıt, hak ve raporlama için kullanmak isterseniz:

```swift
try Monaryo.configure(apiKey: "mpk_…", observerMode: true)

// StoreKit 2
let result = try await product.purchase()
try await Monaryo.shared.recordPurchase(result, presentedOfferingID: "default")
// … ardından uygulamanız transaction.finish() çağırır.

// StoreKit 1: paymentQueue(_:updatedTransactions:) içinde, finishTransaction'dan önce
try await Monaryo.shared.recordPurchase(skPaymentTransaction)
```

- SDK işlemi bitirmez, onaylamaz (acknowledge) ve tüketmez; sunucu da Play onayını size bırakır. Play, üç gün içinde
  onaylanmayan satın almayı iade eder.
- Tüketilebilir ürünü `recordPurchase` başarıyla döndükten **sonra** bitirin ya da tüketin; bitirilen ürün cihazda bulunamaz.
- Bu sürümün ilk açılışında bir kez `syncPurchases()` çağırarak var olan aboneleri aktarın.
- Satın alma, plan değişimi ve hazır paywall `observer_mode_enabled` verir. `recordPurchase` kip kapalıyken `observer_mode_required`
  verir. `observerMode`, `useTestStore` ile birlikte kullanılamaz.

### Yerleşimler (placement)

Aynı uygulamanın farklı yerlerinde (ör. ilk açılış, ayarlar) hangi teklifin ve paywall'un gösterileceğini konsoldan seçin:

```swift
let offerings = try await Monaryo.shared.offerings(placement: "onboarding")

// ya da doğrudan:
PlacementPaywallView(placement: "onboarding", onDismiss: { showPaywall = false })
```

Geçerli teklif, konsolda bu yerleşime atanmış tekliftir. Son başarılı yanıt yerleşim başına saklanır (en çok 20) ve ağ yoksa
kullanılır; önbelleği olmayan yerleşim genel teklife düşmez. Paywall olayları yerleşimle birlikte raporlanır. Yerleşimsiz
çağrılar eskisi gibi çalışır.

### Karşılama akışları (onboarding flows)

Konsolda yayınlanan karşılama akışını (`contracts/flow-v1.json`) tam ekran gösterir (1.3.0, iOS):

```swift
do {
    let result = try await Monaryo.shared.presentFlow(
        "onboarding",
        options: FlowOptions(onRequestNotifications: {
            (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound])) ?? false
        })
    )
    if result.status == .completed { print(result.answers) } // ["goal": ["fitness"]]
} catch {
    // flow_not_found, network_error …: uygulama kendi ilk ekranıyla sürer
}

// SwiftUI ağacında çizmek için:
let flow = try await Monaryo.shared.getFlow("onboarding")
FlowView(flow: flow) { result in onboarded = true }
// 1.4.2: flow.rawDocument, belgeyi sunucunun gönderdiği haliyle (JSONValue) verir; kendi görünümünüz için.
```

Ekran ve yanıt olaylarını (`flow_viewed`, `flow_screen_viewed`, `flow_answer`, `flow_completed`, `flow_dismissed`) SDK gönderir.
Bir soru öznitelik anahtarı tanımlıyorsa yanıtı sunucu abone özniteliği olarak yazar; ayrı `setAttributes` çağrısı gerekmez.
SDK bildirim izni istemez: akıştaki `requestNotifications` eyleminde `FlowOptions.onRequestNotifications` çağrılır, verilmezse akış hemen sürer.
SDK'nın tanımadığı bileşen türleri atlanır; `showPaywall` eylemi yerleşimin paywall'unu açar.
İndirme ve çizim hataları fırlatılır (`flow_not_found`, `network_error`, `decoding_failed`; etkin pencere yoksa
`presentation_unavailable`). UIKit için `FlowViewController` vardır; `onOpenURL` verilmezse bağlantılar sistem tarayıcısında açılır.

### İmzalı yanıt doğrulama

Monaryo, `/sdk/v1/*` yanıtlarını Ed25519 ile imzalar (sözleşme 3.7). SDK her isteğe 16 baytlık rastgele bir `X-Monaryo-Nonce` ekler ve yanıtın imzasını, zamanını (±5 dk) ve nonce'unu CryptoKit ile doğrular; böylece hakların ağda (MITM, sahte sunucu, proxy) değiştirilmediği ve eski bir yanıtın yeniden oynatılmadığı kanıtlanır.

```swift
try Monaryo.configure(
    apiKey: "mpk_live_xxxxxxxx",
    entitlementVerification: .enforced,
    signingPublicKeys: ["<GET /sdk/v1/keys yanıtındaki publicKey>"] // isteğe bağlı
)

let info = try await Monaryo.shared.customerInfo()
switch info.verification {
case .verified: break                 // imza geçerli
case .failed: print("Yanıt doğrulanamadı")
case .notRequested: break             // kip disabled ya da 1.1.0 öncesi önbellek
}
```

- `.informational` (varsayılan): sonuç `CustomerInfo.verification` alanına yazılır, haklar yine döner.
- `.enforced`: doğrulanamayan yanıt `MonaryoError.client` (`code == "signature_verification_failed"`) ile reddedilir ve önbellek güncellenmez; teklifler ve `offerings()` dahil tüm `/sdk/v1` yanıtları için geçerlidir. İmzasız `429`/`5xx` yanıtları (ör. vekil sunucunun `503`'ü) sunucu hatası olarak kalır; böylece güvenilir önbelleğe dönülebilir.
- `.disabled`: nonce gönderilmez, sonuç `notRequested`.
- Anahtar: `signingPublicKeys` verilirse yalnız o anahtarlar kullanılır. Verilmezse anahtar ilk kullanımda `GET /sdk/v1/keys` ile alınıp cihazda saklanır (TOFU); anahtar kimliği değişirse (döndürme) uç yeniden okunur (aynı kimlik için en çok dakikada bir).
- Önbellekten dönen `CustomerInfo`, kaydedildiği andaki doğrulama sonucunu taşır.

### Sunucuya ulaşılamazken geçici hak

Satın alma tamamlandığında Monaryo sunucusuna ulaşılamıyorsa (ağ hatası ya da `5xx`) SDK, App Store işlemini cihazda doğrulayıp hakkı
geçici olarak açar. `purchase` hata vermez ve dönen hakta `isProvisional` `true` olur: cihazda doğrulandı, sunucu henüz onaylamadı.

```swift
try Monaryo.configure(apiKey: "mpk_live_xxxxxxxx", offlinePurchaseAccess: true) // false: kapalı

if info.hasProvisionalEntitlements { showPendingNote() } // "satın almanız onaylanıyor" notu
```

- **Süre:** en çok 3 gün; ürünün süresi ya da mağazadaki bitiş daha erkense o an. `expiresAt` bu anı gösterir.
- **Sunucu dönünce** işlem kendiliğinden gönderilir ve sunucunun yanıtı geçerli olur. Sunucu reddederse ya da mağaza iade bildirirse
  hak hemen kapanır.
- **Açılmadığı durumlar:** sunucunun açık reddi (`4xx`), bekleyen ödeme, iade, tüketilebilir ürün, başka kullanıcının işlemi, test/canlı
  ortam karışması ve ürün-hak eşlemesi cihaza hiç inmemiş uygulama. Eşleme teklifler okununca imzalı olarak gelir.
- **Varsayılan:** `informational` kipinde açık, `enforced` kipinde kapalı. `enforced` yalnız sunucunun imzaladığı hakka güvenir; geçici hakkı
  isterseniz `true` verin. `disabled` kipinde, gözlemci kipinde ve Test Store'da her zaman kapalıdır.
- Geçici hak varken `verification` `verified` olmaz. Sunucunuzda açtığınız içerik için hakkı sunucudan doğrulayın: geçici hak sunucuda görünmez.
- Geri yükleme ve cüzdan bakiyesi kapsam dışıdır; ikisi de sunucu yanıtı ister.
- Xcode'un yerel StoreKit testindeki işlemler geçici hak açmaz; Sandbox hesabıyla sınayın.

Kuralların tamamı: [sözleşme 7.7](https://github.com/monaryo/monaryo/blob/main/contracts/sdk-v1.md).

### Apple Ads kaynağı

İndirmenin hangi Apple Ads kampanyasından geldiğini müşteri kaydına yazar. Yalnız siz çağırınca çalışır; SDK kendiliğinden jeton toplamaz.

```swift
let status = try await Monaryo.shared.collectAppleAdsAttribution() // .pending, .attributed, .notAttributed, .unknown
```

- İlk açılışta bir kez çağırın. Sonuç genellikle birkaç saniyede sunucuda yazılır; sonucu bilinen müşteride yeni istek Apple'a gitmez.
- Müşterinin `$appleAds…` özniteliklerinde kampanya, reklam grubu, anahtar kelime ve reklam **kimlikleri** görünür; kitlelerde ve kaynak
  kırılımında kullanılır. Adlar Apple Ads hesabının bağlanmasını ister ve bu sürümde yoktur.
- App Tracking Transparency izni gerekmez; izin verilmişse Apple etkileşim tarihini de gönderir. Verinin kullanımını App Privacy
  yanıtlarınızda siz bildirirsiniz.
- iOS 14.3 ve macOS 11.1 gerekir. Jeton alınamazsa `apple_ads_unavailable` döner.

Ayrıntı: [sözleşme 3.15](https://github.com/monaryo/monaryo/blob/main/contracts/sdk-v1.md).

### Teklifler

```swift
// Uygulamanın etkin teklifleri ve kullanıcının uygunluğu (GET /sdk/v1/offers)
let offers = try await Monaryo.shared.offers(productID: package.storeProduct.productIdentifier)

if let offer = offers.first(where: { $0.store == .apple && $0.kind == .promotional && $0.isEligible }) {
    // Promosyon: SDK önce sunucu imzasını alır (POST /sdk/v1/offers/sign), sonra aynı appAccountToken ile satın alır
    let result = try await Monaryo.shared.purchase(package: package, offer: offer)
    print(result.customerInfo.activeEntitlements.keys)
}

// Win-back teklifi (iOS 18+ / macOS 15+): aynı çağrı, imza gerekmez
// Teklif kodu: satın alma değil, sistem kod ekranı
try await Monaryo.shared.presentOfferCodeRedeemSheet()
```

- `StoreOffer` alanları: `store`, `kind` (`.promotional`, `.winBack`, `.offerCode`, `.developerOffer`; bilinmeyen türler `kind.rawValue` ile korunur), `productID`, `offerIdentifier`, `displayName`, `isEligible`, `requiresSignature`, `code`, `redemptionURL`.
- Promosyon teklifinde imza yanıtında JWS varsa StoreKit `promotionalOffer(_:compactJWS:)`, yoksa eski `promotionalOffer(offerID:keyID:nonce:signature:timestamp:)` kullanılır; imza önbelleğe alınmaz.
- Teklif kodları, Google teklifleri, Test Store ve iOS 18 öncesinde win-back için `purchase(package:offer:)` `offer_not_supported` döndürür. Win-back teklifi StoreKit ürününde yoksa `offer_not_eligible` döner. Sunucu hataları: `offer_not_found`, `offer_not_eligible`.
- `presentOfferCodeRedeemSheet()`: iOS 16+ `AppStore.presentOfferCodeRedeemSheet(in:)`, iOS 15'te StoreKit 1 kod ekranı, macOS 15+ `presentOfferCodeRedeemSheet(from:)`; macOS 12–14'te `presentation_unavailable`. Kullanılan kodun işlemi `Transaction.updates` ile otomatik bildirilir.

### Test Store

Gerçek mağaza olmadan (simülatör, CI, demo) satın alma akışını denemek için. Konsolda uygulama için Test Store'u açın.

```swift
#if DEBUG
try Monaryo.configure(apiKey: "mpk_test_xxxxxxxx", useTestStore: true)
#endif

let package = try await Monaryo.shared.offerings().current?.annual
// package.storeProduct.isTestStoreProduct == true, hasPrice == false, localizedTitle == ürün kimliği
let result = try await Monaryo.shared.purchase(package: package!) // POST /sdk/v1/test-store/purchases
```

- Ürünler fiyatsızdır: `price` 0, `localizedPriceString` boş, `currencyCode` `nil`; dönem paket kimliğinden (`$annual` → 1 yıl …) türetilir. Ürün kimliği Apple kimliği, yoksa Google kimliğinin `:` öncesidir.
- Satın alma `POST /sdk/v1/test-store/purchases` ile yapılır, `CustomerInfo` güncellenir ve dinleyiciler bilgilendirilir. `restorePurchases()` bilgiyi sunucudan zorla yeniler. StoreKit ve `Transaction.updates` kullanılmaz.
- Test Store kapalıysa `test_store_disabled` döner. Test işlemleri her zaman sandbox'tır; yenileme/iptal/iade konsoldan simüle edilir.

### Customer Center

Abonelerin satın alımlarını görüp yönetebileceği hazır ekran:

```swift
.sheet(isPresented: $hesapAcik) {
    CustomerCenterView(
        options: CustomerCenterOptions(
            supportEmail: "destek@ornek.com",           // ya da supportURL
            strings: ["title": "Hesabım"]               // isteğe bağlı metin geçersiz kılma
        ),
        onRestoreCompleted: { info in isPremium = info.isEntitlementActive("premium") }
    )
}
```

UIKit:

```swift
present(CustomerCenterViewController(options: CustomerCenterOptions(supportEmail: "destek@ornek.com")), animated: true)
```

- Etkin abonelikler ve haklar: durum (etkin, ek süre, ödeme alınamadı, duraklatıldı, sona erdi, iptal), yenilenme ya da bitiş tarihi (cihaz yerelinde), mağaza ve Sandbox/Test rozeti. Etkin satın alım yoksa boş durum; yüklenirken ilerleme; hata olursa "Yeniden dene".
- Eylemler: **Aboneliği yönet** (iOS'ta `AppStore.showManageSubscriptions(in:)`, olmazsa `managementURL`; Google aboneliğinde Play abonelik sayfası), **Satın alımları geri yükle** (sonuç iletisiyle), **İade iste** (Apple aboneliklerinde ürünün son işlemi için `Transaction.beginRefundRequest(for:in:)`), **Destekle iletişime geç** (`supportEmail` → konu satırında `appUserID` olan `mailto:`, yoksa `supportURL`; ikisi de yoksa gizli).
- **İptal ve iade akışı** (1.4.0): konsolda (Satın Alma Kurulumu → Müşteri merkezi) açıldığında **Aboneliği iptal et** ve **İade iste** eylemleri isteğe bağlı neden anketini, nedene uygun teklifi ve mağazanın ekranını gösterir. Kullanıcı her adımda doğrudan mağazaya geçebilir; ayar 3 saniyede okunamazsa mağaza beklemeden açılır. Apple'ın iade ekranı akış kapalıyken de kullanılabilir.
- **App Store iletileri** (1.4.0, iOS 16+): StoreKit ödeme sorunu, fiyat artışı onayı ve win-back iletilerini uygulama öne gelince kendisi gösterir. Bekletmek için açılışta `Monaryo.deferStoreMessages()`, göstermek için uygun anda `try Monaryo.showStoreMessages()` çağırın (yalnız seçilen nedenler: `showStoreMessages([.billingIssue])`).
- Metinler 30 dildedir (tr, en, de, fr, es, pt, it, ar, ru, ja, he, nl, pl, uk, ro, cs, hu, el, bg, sv, da, nb, fi, zh, ko, hi, id, vi, th, az). Cihaz dili kullanılır, bölge eki atılır (`pt-BR` → `pt`), listede olmayan dil İngilizceye düşer. Dil `localeOverride` ile seçilebilir, metinler `CustomerCenterOptions.stringKeys` anahtarlarıyla geçersiz kılınabilir. Arapça ve İbranicede ekran sağdan sola çizilir. Açık/koyu tema cihazı izler; Dynamic Type ve VoiceOver desteklenir.

### Hatalar

Tüm hatalar `MonaryoError` tipindedir ve `code`, `status`, `traceId` alanlarını taşır. Sunucu hatalarında `knownCode` sözleşmedeki kodun tip güvenli karşılığını (`.invalidApiKey`, `.storeVerificationFailed`, `.productNotConfigured`, `.offerNotEligible`, `.testStoreDisabled` …), `fields` ise doğrulama ayrıntılarını verir. Destek talebi açarken `traceId` değerini paylaşın.

1.1.0'dan itibaren yeni yerel hatalar `MonaryoError.client(ClientError)` üzerinden taşınır (`ClientError.Code`: `signatureVerificationFailed`, `offerNotSupported`, `offerNotEligible`, `presentationUnavailable`). `MonaryoError.Code` ve `ClientError.Code` genişletilebilir yapılardır: **minor sürümlerde yeni hatalar eklenebilir; `switch` ifadelerinde her zaman `default` kullanın** ve mümkünse `error.code` / `error.knownCode` ile karşılaştırın:

```swift
catch let error as MonaryoError {
    switch error.code {
    case "signature_verification_failed": showSecurityWarning()
    case MonaryoError.Code.offerNotEligible.rawValue: showOfferExpired()
    default: showPurchaseFailed()   // error.localizedDescription günlük içindir
    }
}
```

`429`, `502`, `503` ve `504` yanıtlarında SDK üstel geri çekilmeyle en çok 3 deneme yapar; diğer `4xx` yanıtları yeniden denenmez. İstek zaman aşımı 15 saniyedir.

#### Satın alma hata nedenleri

Mağaza kaynaklı hatalar 1.4.0 ile iki ek alan taşır: `failureReason` (bütün platformlarda aynı neden) ve `storeCode` (mağazanın ham kodu, ör. `StoreKitError.networkError`). `code` değişmez: StoreKit hataları `store_error` kodunu korur. Nedenlerin tam tablosu ve "uygulama ne yapmalı" sütunu SDK sözleşmesinin 7.5 bölümündedir (`contracts/sdk-v1.md`, "Satın alma hata nedenleri"); sabitler `MonaryoError.FailureReason` altındadır.

| `failureReason` | StoreKit 2 |
|---|---|
| `cancelled` | `StoreKitError.userCancelled` (`MonaryoError.purchaseCancelled`) |
| `pending` | `.pending` (`MonaryoError.paymentPending`) |
| `network_error` | `StoreKitError.networkError` |
| `billing_unavailable` | `PurchaseError.purchaseNotAllowed` |
| `feature_not_supported` | `StoreKitError.unsupported` |
| `product_not_available` | `PurchaseError.productUnavailable`, `StoreKitError.notAvailableInStorefront` |
| `offer_not_eligible` | `PurchaseError.ineligibleForOffer` |
| `offer_invalid` | `invalidOfferIdentifier`, `invalidOfferPrice`, `invalidOfferSignature`, `missingOfferParameters` |
| `not_entitled` | `StoreKitError.notEntitled` |
| `developer_error` | `PurchaseError.invalidQuantity` |
| `store_problem` | `StoreKitError.systemError`, `.unknown`, bilinmeyen |

```swift
catch let error as MonaryoError {
    switch error.failureReason {
    case MonaryoError.FailureReason.cancelled: break
    case MonaryoError.FailureReason.networkError: showRetry()
    case MonaryoError.FailureReason.billingUnavailable: showPaymentsDisabledHelp()
    default: showPurchaseFailed()   // error.storeCode değerini destek kaydına ekleyin
    }
}
```

`storeCode` ve hata açıklaması kişisel veri içermez.

### Günlük düzeyi

SDK sistem günlüğüne (`os.Logger`, alt sistem `com.monaryo.sdk`) yazar. Ayrıntı düzeyini `Monaryo.logLevel` belirler (1.4.0): `.none`, `.error`, `.warn` (varsayılan), `.info`, `.debug`.

```swift
#if DEBUG
Monaryo.logLevel = .debug
#endif
```

Günlüklerde API anahtarı, jeton, JWS, kullanıcı kimliği ya da e-posta bulunmaz; hataların yalnız kodu, HTTP durumu ve `trace_id` değeri yazılır.

## App Store Connect'te yapılacaklar

1. **Sözleşmeler:** *Business → Agreements* bölümünde **Paid Apps** sözleşmesini imzalayın; banka ve vergi bilgilerini tamamlayın. Bu yapılmadan ürünler StoreKit'te görünmez.
2. **Ürünler:** Uygulamanızın *Monetization* bölümünde abonelik grubunu ve abonelikleri (ya da tek seferlik ürünleri) oluşturun. Her ürün için fiyat, yerelleştirilmiş ad/açıklama ve inceleme ekran görüntüsü girin. Ürünler en az **Ready to Submit** durumunda olmalıdır.
3. **Monaryo eşlemesi:** Monaryo panelinde aynı ürün kimliklerini (ör. `com.acme.premium.annual`) tanımlayın, haklara (entitlement) bağlayın ve tekliflerin paketlerine `apple` ürün kimliği olarak girin. Panelde uygulamanın **bundle kimliğinin** Xcode'daki ile birebir aynı olduğundan emin olun; aksi halde doğrulama `store_verification_failed` döndürür.
4. **Uygulama içi satın alma anahtarı:** *Users and Access → Integrations → In-App Purchase* bölümünden bir anahtar oluşturun ve Monaryo panelindeki Apple mağaza ayarlarına Issuer ID, Key ID ve `.p8` dosyasını yükleyin (anahtarı kaynak koda koymayın).
5. **Sunucu bildirimleri:** Uygulamanın *App Information → App Store Server Notifications* bölümüne **Version 2** olarak Monaryo adresini girin: `https://api.monaryo.com/stores/apple/{appId}/notifications` (`{appId}` Monaryo panelindeki uygulama kimliğidir). Production ve Sandbox için ayrı ayrı girin.
6. **Xcode:** Hedefin *Signing & Capabilities* sekmesine **In-App Purchase** yeteneğini ekleyin.
7. **Test:** Geliştirme sırasında bir StoreKit Configuration dosyası ya da App Store Connect'teki **Sandbox** test hesaplarıyla deneyin. Sandbox işlemleri için Monaryo'nun sandbox ortamına ait `mpk_` anahtarını kullanın; ortam uyuşmazsa `environment_mismatch` döner.

## Gizlilik bildirimi (Privacy manifest)

Paket `PrivacyInfo.xcprivacy` içerir; SwiftPM dosyayı `MonaryoSwift_MonaryoSwift.bundle` kaynak paketiyle uygulamaya koyar ve
Xcode'un **Generate Privacy Report** çıktısında görünür. Bildirilenler:

| Veri türü (Apple adı) | Ne zaman | Amaç | Kullanıcıya bağlı | Takip |
|---|---|---|---|---|
| Purchase History | Satın alma, geri yükleme ve işlem bildirimleri | App Functionality, Analytics | Evet | Hayır |
| User ID | Her istekte `appUserId` (anonim kimlik dahil) | App Functionality, Analytics | Evet | Hayır |
| Product Interaction | Paywall gösterim, kapatma, satın alma başlatma ve satın alma denemesi sonucu olayları | Analytics | Evet | Hayır |
| Other Data Types | Cihaz bölge kodu, dili ve uygulama sürümü | App Functionality, Analytics | Evet | Hayır |

Required reason API: yalnız `UserDefaults` (`CA92.1`; kimlik, önbellek ve olay kuyruğu uygulamanın kendi alanında saklanır).

SDK kendiliğinden e-posta, ad, telefon, push jetonu ya da reklam kimliği toplamaz. `setEmail`, `setDisplayName`,
`setPhoneNumber`, `setPushToken`, `setAdvertisingId` ya da `setAttributes` ile gönderdiğiniz verileri App Store Connect
**App Privacy** yanıtlarınıza ve uygulamanızın kendi `PrivacyInfo.xcprivacy` dosyasına siz eklersiniz. Reklam kimliği için
ayrıca App Tracking Transparency izni gerekir.

## Test

```bash
swift build
swift test
xcodebuild -scheme MonaryoSwift -destination 'generic/platform=iOS Simulator' build
```

Ağ katmanı `HTTPTransport`, mağaza katmanı `StoreKitClient` protokolü arkasındadır; birim testleri StoreKit ve ağ olmadan çalışır.

## Bilinen sınırlamalar

- Web ödemesi (Stripe, Paddle, iyzico; sözleşme 3.11) bu SDK'da başlatılmaz: mobil uygulamada dijital ürünler için mağazanın satın alması gerekir. Web'de alınan haklar `CustomerInfo`'da görünür (`store`: `.stripe`, `.paddle`, `.iyzico`); Customer Center bu aboneliklerde mağazayı "Web" gösterir ve nereden yönetileceğini yazar. Web için `@monaryo/sdk` kullanın; gizli anahtarı (`msk_`) uygulamaya koymayın.
- Amazon Appstore iOS ve macOS'ta yoktur; bu SDK Amazon'dan satın almaz. Android'de Amazon'dan alınan abonelik `store: .amazon` olarak görünür ve Amazon hesabından yönetilir.
- Yalnız Apple (StoreKit 2) desteklenir; StoreKit 1 yalnız iOS 15'teki teklif kodu ekranı için kullanılır.
- Google teklifleri (`developer_offer`) iOS/macOS'ta satın alınamaz; Customer Center'daki "İade iste" yalnız Apple satın alımlarında görünür.
- Anahtar gömülmezse (`signingPublicKeys`) ilk anahtar ilk kullanımda güvenle (TOFU) alınır; en güçlü koruma için açık anahtarı uygulamaya gömün.
- `restorePurchases()` varsayılan olarak `AppStore.sync()` çağırmaz; StoreKit 2'nin cihazda tuttuğu `Transaction.currentEntitlements` kullanılır. Eşitlemek için `restorePurchases(syncWithAppStore: true)` kullanın.
- App Store'dan başlatılan satın alma (`PurchaseIntent`) iOS 16.4 / macOS 14.4 ve üstünde çalışır. Kendi paywall'unu çizen uygulamalarda satın alma denemesi olayı paketin teklifindeki paywall bilgisini taşır.
- Geri yükleme ve `Transaction.updates` ile bildirilen işlemlerde yerel fiyat (`priceMicros`/`currency`) gönderilmez; yalnız `purchase(package:)` gönderir.
- `EntitlementInfo.isActive` sunucunun `requestedAt` anındaki hesaplamasıdır; çevrimdışı önbellekten dönen değer güncel olmayabilir.
- Paywall'un kendi metinleri belgeden yerelleştirilir; SDK'nın ekranda gösterdiği hata iletileri (satın alma/geri yükleme hatası, paywall çizilemedi ekranı) ve Customer Center metinleri 30 dildedir, listede olmayan dil İngilizceye düşer. `MonaryoError.localizedDescription` geliştiriciye yönelik Türkçe tanı metnidir; kullanıcıya göstermeyin, `code` ve `failureReason` değerlerine göre kendi metninizi yazın.
- Görseller `AsyncImage` ile yüklenir ve sistemin URL önbelleğini kullanır; çevrimdışında daha önce yüklenmemiş görsel yerine yüzey rengi gösterilir.
- Paywall ve satın alma denemesi olayları yalnız paywall açıkken, satın alma ya da geri yükleme sonuçlandığında, SDK açılışında ve `offerings()` başarılı olduğunda gönderilmeye çalışılır; arka planda zamanlayıcı yoktur.
