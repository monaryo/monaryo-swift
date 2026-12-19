# Değişiklik günlüğü

MonaryoSwift'teki önemli değişiklikler bu dosyada tutulur.
Biçim [Keep a Changelog 1.1.0](https://keepachangelog.com/en/1.1.0/) kurallarını izler; sürümler
[Semantic Versioning](https://semver.org/spec/v2.0.0.html) ile numaralandırılır.

## [1.4.2] - 2026-12-19

### Added

- `MonaryoFlow.rawDocument`: akış belgesi sunucunun gönderdiği haliyle (`JSONValue`); tanınmayan alanlar korunur.

### Fixed

- Sunucunun kesin olarak reddettiği satın alma (408 ve 429 dışındaki 4xx) artık her açılışta yeniden gönderilmez; işlem cihazda
  7 gün reddedildi olarak tutulur, sonra bir kez daha denenir. Kullanıcının ödemesi mağazada kalır.

## [1.4.1] - 2026-12-19

### Added

- Customer Center metinleri 30 dilde: tr, en, de, fr, es, pt, it, ar, ru, ja, he, nl, pl, uk, ro, cs, hu, el, bg, sv, da, nb, fi, zh, ko, hi, id, vi, th, az. Daha önce yalnız Türkçe ve İngilizceydi.
  Bölge eki atılır, SDK'da olmayan dil İngilizceye düşer; metin geçersiz kılmaları aynen çalışır.
- `CustomerCenterOptions.stringKeys` içinde yeni `error.message` anahtarı: bilgiler yüklenemediğinde gösterilen açıklama.

### Fixed

- Hazır ekranlarda kullanıcıya gösterilen hata iletileri (satın alma, geri yükleme, çizilemeyen paywall, Customer Center yüklemesi) cihaz
  dilindedir; daha önce yalnız Türkçeydi. `MonaryoError` kodları ve `localizedDescription` değişmedi.
- Customer Center Arapça ve İbranicede uygulamanın yönünden bağımsız olarak sağdan sola çizilir.

## [1.4.0] - 2026-12-17

### Added

- Sunucuya ulaşılamazken geçici hak (sözleşme 7.7): satın alma ağ hatası ya da `5xx` yüzünden bildirilemezse, mağazanın cihazda doğruladığı
  işlem hakkı en çok 3 gün geçici olarak açar. `EntitlementInfo.isProvisional` ve `CustomerInfo.hasProvisionalEntitlements` bunu bildirir;
  sunucu dönünce işlem gönderilir ve sunucunun yanıtı geçerli olur. `offlinePurchaseAccess` ile açılır ya da kapatılır.
- Apple Ads kaynağı (sözleşme 3.15): `collectAppleAdsAttribution()` AdServices jetonunu gönderir, sunucu kampanya kimliklerini müşterinin özniteliklerine
  yazar. Yalnız çağrılınca toplanır. Jeton alınamazsa `apple_ads_unavailable` döner.
- Web satın alma bağlantısı (sözleşme 3.16): `redeemWebPurchase(…)`, kimliksiz ödeyen alıcının kodunu ya da uygulamayı açan adresi alıp satın almayı
  o anki kullanıcıya bağlar. Yeni hata kodları: `redemption_code_invalid`, `redemption_code_expired`, `redemption_code_used`.
- `insufficient_funds` hata nedeni sabiti (sözleşme 7.5): Android SDK'nın yetersiz bakiyede bildirdiği nedendir.
- Customer Center iptal ve iade akışı (sözleşme 3.14): konsolda açıldığında "Aboneliği iptal et" ve "İade iste" eylemleri isteğe
  bağlı neden anketi, nedene uygun bir teklif ve ardından mağazanın ekranını gösterir. Her adımda doğrudan mağazaya geçilebilir;
  ayar 3 saniyede okunamazsa mağaza beklemeden açılır. Akış kapalıysa ekran değişmez.
  Teklifler: promosyon, win-back (iOS 18+), plan değişikliği, destek, ileti ve süreli erişim. Yeni metinler `stringKeys` ile değiştirilebilir.
- `Monaryo.deferStoreMessages()` ve `Monaryo.showStoreMessages(_:)` (iOS 16+): App Store iletilerini (ödeme sorunu, fiyat artışı onayı,
  win-back) bekletip uygun anda gösterir. Çağrılmazsa StoreKit iletileri kendisi gösterir.
- Satın alma hata nedenleri (sözleşme 7.5): `MonaryoError.failureReason` ve `MonaryoError.storeCode`; sabitler
  `MonaryoError.FailureReason` altında. `StoreKitError` ve `Product.PurchaseError` durumları ortak nedenlere eşlenir
  (ör. `network_error`, `billing_unavailable`, `product_not_available`, `offer_invalid`). `code` değişmez: StoreKit hataları
  `store_error` kodunu ve `MonaryoError.store` durumunu korur.
- Satın alma denemesi olayları (sözleşme 3.6.1): `purchase`, teklifli satın alma, `changeSubscription`, hazır paywall ve
  `restorePurchases` sonucunu SDK kendisi kuyruğa yazar (`purchase_completed`, `purchase_cancelled`, `purchase_pending`,
  `purchase_failed`, `restore_completed`, `restore_failed`). Paket, paywall, yerleşim ve deney bilgisi eklenir; onay bekleyen
  ödeme sonradan tamamlanınca `purchase_completed` gönderilir. Gözlemci kipinde gönderilmez; olay gönderimi satın alma sonucunu
  etkilemez.
- Satın almanın aboneye bağlanması (sözleşme 7.6): bütün StoreKit satın almaları `appUserID`'den türetilen `appAccountToken`
  ile yapılır; promosyon teklifinin imza isteği de aynı değeri kullanır. `Monaryo.appAccountToken(forAppUserID:)` gözlemci
  kipindeki uygulamalar içindir.
- App Store'dan başlatılan satın alma: `PurchaseIntent.intents` dinlenir (iOS 16.4+ / macOS 14.4+). Varsayılan olarak SDK satın
  almayı tamamlar; `configure(purchaseIntentHandler:)` ile ertelenip `purchase(intent:)` ile sonra başlatılabilir
  (`StorePurchaseIntent`, `PurchaseIntentDecision`, `PurchaseIntentHandler`).
- `restorePurchases(syncWithAppStore:)`: isteğe bağlı `AppStore.sync()` (varsayılan kapalı; kullanıcıdan parola isteyebilir).
- `Monaryo.logLevel` (`.none`, `.error`, `.warn`, `.info`, `.debug`; varsayılan `.warn`). SDK günlükleri bu düzeye bağlıdır ve
  anahtar, jeton, JWS, kullanıcı kimliği ya da e-posta içermez.
- Paywall bileşenleri: geri sayım, video, karusel ve plan sekmeleri (`PaywallComponent.countdown`, `.video`, `.carousel`, `.tabs`)
  ile koşullu görünürlük (`PaywallDocument.visibility`). Yeni bağımlılık ya da izin gelmez. `PaywallComponent` üzerinde bütün
  durumları sayan `switch` yazan uygulamalar yeni durumları eklemelidir.
- Özel değişkenler: `Monaryo.setPaywallVariables(_:)` ve `PaywallDocument.variables`; metinlerde `{{custom.ad}}`.
- Çıkış teklifi: satın almadan kapatılan paywall yerinde ikinci ekranla değişir (`PaywallInfo.exitOffer`); olayları
  `exitOffer: true` taşır. `PaywallInfo.linkedOfferings`, geri sayım bitince geçilen teklifi verir.

### Changed

- `informational` doğrulama kipinde geçici hak varsayılan olarak açıktır: sunucuya ulaşılamadığı için `network_error` ya da `5xx` ile biten
  satın alma, koşullar sağlanınca artık başarılı döner. Eski davranış için `offlinePurchaseAccess` değerini `false` verin. `enforced` kipinde varsayılan kapalıdır.
- `POST /sdk/v1/purchases` geçici ağ hatasında (zaman aşımı, kopan bağlantı vb.) aynı `Idempotency-Key` ile en çok 3 kez denenir.
- Açılışta `Transaction.unfinished` taranır: bildirilemeyen işlemler Monaryo'ya gönderilir ve 200'den sonra bitirilir
  (gözlemci kipinde bitirilmez).
- `MonaryoError.store` açıklaması artık StoreKit'in ham dökümünü değil, mağaza kodunu ve kişisel veri içermeyen bir açıklamayı taşır.
- Promosyon teklifinde `appAccountToken` rastgele değil, kullanıcıdan türetilen değerdir.

### Fixed

- Ağa uzun süre çıkmayan cihazda süresi dolmuş hak açık kalmaz: önbellek kaydı üç günden eskiyse `expiresAt` zamanı geçmiş
  haklar etkin sayılmaz (sözleşme bölüm 7). Daha yeni kayıtta sunucunun son hesabı geçerlidir.

## [1.3.0] - 2026-12-14

### Added

- Karşılama akışları (sözleşme 3.13 ve 7.4): `presentFlow(_:options:)`, `getFlow(_:)`, `FlowView`, `FlowViewController`, `FlowOptions`
  ve `FlowResult`. Bildirim iznini uygulama `FlowOptions.onRequestNotifications` ile ister; tanınmayan bileşen türleri atlanır.
  Yanıt öznitelikleri sunucuda yazılır.
- `MonaryoError.Code.flowNotFound` (`flow_not_found`).
- Rezerve abone özniteliği `$refundDataConsent` (Apple iade incelemesi için bilgi paylaşma izni): `SubscriberAttributeKey.refundDataConsent`.

## [1.2.0] - 2026-12-14

### Added

- `Store.amazon`: kullanıcının Android'de Amazon Appstore'dan aldığı abonelik doğru mağaza adıyla görünür. iOS'ta Amazon'dan satın alınamaz.
- Plan değişimi: `changeSubscription(to:)`. Değişimi App Store'daki abonelik grubu yönetir.
- Gözlemci kipi: `configure(observerMode:)`, `recordPurchase(_:presentedOfferingID:)`, `syncPurchases()`. Uygulama kendi satın alma
  kodunu korur; SDK işlem bitirmez, onaylamaz ve tüketmez.
- Yerleşimler (placement): `offerings(placement:)`, `PlacementPaywallView` ve `PaywallInfo.placement`; önbellek
  yerleşim başınadır, paywall olayları yerleşimi bildirir.
- Hata kodları: `observer_mode_enabled`, `observer_mode_required`, `transaction_not_found`.
- `trackPaywallEvent(_:offering:packageID:)` ve `flushPaywallEvents()`: kendi paywall'unu çizen uygulamalar için.
- `cachedCustomerInfo`: cihazdaki son bilgi, ağa çıkmadan.
- Web ödemeleri (sözleşme 3.11): `Store.paddle`, `Store.iyzico`, `Store.isWeb` ve yalnız bilgi amaçlı `Package.webProduct`
  (`WebProduct`). SDK web ödemesi başlatmaz; satın alma StoreKit ile yapılır.
- Customer Center: web aboneliğinde yönetim adresi yoksa aboneliğin nereden yönetileceğini anlatan metin
  (`manage.web_notice`, tr ve en).

### Changed

- `Store` yeni değerler aldı: `default` dalı olmayan `switch` ifadelerinize bu değerleri ekleyin.

## [1.1.0] - 2026-12-12

### Added

- İmzalı yanıt doğrulama (trusted entitlements, sözleşme 3.7): `/sdk/v1/*` isteklerinde her denemede 16 baytlık
  rastgele `X-Monaryo-Nonce`; yanıt imzası CryptoKit `Curve25519.Signing` (Ed25519) ile doğrulanır.
  - `configure(..., entitlementVerification:signingPublicKeys:useTestStore:)` varsayılanlı yeni parametreler
    (`EntitlementVerificationMode`: `.disabled`, `.informational` (varsayılan), `.enforced`).
  - `CustomerInfo.verification` (`CustomerInfo.VerificationResult`: `notRequested`, `verified`, `failed`);
    önbellekte kaydedildiği andaki sonuçla saklanır.
  - Uygulamaya gömülü anahtarlar (`signingPublicKeys`) ya da `GET /sdk/v1/keys` ile alınıp cihazda saklanan
    anahtarlar; bilinmeyen anahtar kimliğinde anahtarlar yeniden okunur (aynı kimlik için en çok dakikada bir).
- Teklifler (sözleşme 3.8): `offers(productID:)`, `purchase(package:offer:)` (Apple promosyon teklifi: sunucu
  imzası + `appAccountToken`, JWS varsa `promotionalOffer(_:compactJWS:)`; win-back: iOS 18+ / macOS 15+) ve
  `presentOfferCodeRedeemSheet()`. Yeni `StoreOffer` modeli (genişletilebilir `StoreOffer.Kind`).
- Test Store (sözleşme 3.9): `useTestStore: true` iken fiyatsız Test Store ürünleri
  (`StoreProduct.isTestStoreProduct`, `StoreProduct.hasPrice`), `POST /sdk/v1/test-store/purchases` ile satın alma
  ve sunucudan zorla yenilenen geri yükleme.
- Customer Center: SwiftUI `CustomerCenterView`, UIKit `CustomerCenterViewController` ve `CustomerCenterOptions`
  (destek e-postası/adresi, dil, metin geçersiz kılmaları). Abonelik yönetimi, geri yükleme, Apple iade isteği ve
  destek iletişimi; Türkçe/İngilizce metinler, açık/koyu tema, Dynamic Type ve VoiceOver.
- `MonaryoError.client(ClientError)`: yeni yerel hatalar için tek, genişletilebilir yol. `ClientError.Code`
  değerleri: `signature_verification_failed`, `offer_not_supported`, `offer_not_eligible`,
  `presentation_unavailable`.
- Sunucu hata kodları: `invalid_nonce`, `offer_not_found`, `offer_not_eligible`, `test_store_disabled`.
- `SubscriptionInfo.storeIdentifier` (ham mağaza değeri, ör. `test`) ve `SubscriptionInfo.isTestStore`.
- `Monaryo.entitlementVerification` ve `Monaryo.usesTestStore` salt okunur özellikleri.
- Apple gizlilik bildirimi `PrivacyInfo.xcprivacy` pakete eklendi (toplanan veri türleri ve `UserDefaults` için `CA92.1`);
  SwiftPM kaynak paketiyle uygulamaya girer.
- Oyun cüzdanı (sözleşme 3.10): `wallet()`, `walletTransactions(currency:limit:cursor:)` ve
  `spendCurrency(_:amount:reference:idempotencyKey:)`; `Wallet`, `WalletBalance`, `WalletTransaction` (genişletilebilir
  `Reason`), `WalletTransactionPage`, `WalletOperation`. Harcama bütün otomatik denemelerde (ağ hatası dahil) aynı
  `Idempotency-Key` ile gider; anahtar `MonaryoError.idempotencyKey` ile okunur.
- Hata kodları: `insufficientBalance`, `idempotencyKeyReused`, `clientSpendDisabled`, `currencyNotFound`,
  `balanceLimitExceeded`; `ClientError.Code.validationFailed` / `.decodingFailed` ve `ClientError.fields`.
- `.enforced` kipte imzası doğrulanamayan `429`/`5xx` yanıtı, gövdesi okunmadan geçici sunucu hatası olur (sözleşme 3.7.3);
  diğer bütün durumlarda imza zorunludur.

### Changed

- SDK başlığı `X-Monaryo-SDK: swift/1.1.0`.
- `MonaryoError.Code` artık `enum` değil, genişletilebilir bir `RawRepresentable` yapı. `.invalidApiKey` gibi
  sabitler, `knownCode == .rateLimited` karşılaştırmaları ve `case .invalidApiKey?` desenleri aynen çalışır.
- Paywall, fiyatı olmayan (Test Store) ürünlerde fiyat satırına yalnız dönemi yazar.
- `Store` enum'una `test` (Test Store) ve `promotional` (sunucudan verilen promosyonel hak) eklendi; bu değerler
  1.0.0'da `unknown` olarak çözülüyordu.
- Teklifli satın almalarda `POST /sdk/v1/purchases` gövdesine ürünün liste fiyatı (`priceMicros`/`currency`)
  yazılmaz; ödenen tutar teklif nedeniyle farklıdır.

### Fixed

- Paywall metinlerinde değeri boş olan yer tutucu (ör. Test Store'da fiyatsız üründe `{{price}}`) artık bitişiğindeki
  ayraçla birlikte kaldırılıyor; düğmede "/ yıl ile devam et" gibi yarım metin kalmıyor. Kural JS SDK'sıyla aynı.
- Paywall olayları (`paywall_impression`, `purchase_started`, `paywall_close`) artık her zaman oluştukları sırayla
  kuyruğa yazılır.

### Geçiş notları (1.0.0 → 1.1.0)

- Kaynak uyumluluğu: mevcut `configure(apiKey:appUserID:baseURL:)` çağrıları değişmeden derlenir. Varsayılan kip
  `informational` olduğundan haklar imza doğrulanamasa da döner; sonucu `CustomerInfo.verification` ile izleyin.
- `MonaryoError` üzerinde `default` dalı olmayan kapsamlı `switch` yazdıysanız yeni `case .client` için bir dal
  ekleyin (ya da `default` kullanın). `MonaryoError.Code` üzerinde kapsamlı `switch` için de `default` gerekir.
  Bundan sonra yeni hatalar yeni `case` olarak değil, `ClientError.Code` / `MonaryoError.Code` değerleri olarak
  eklenecektir; minor sürümlerde `switch` ifadelerinizin bozulmaması için her zaman `default` kullanın.
- `Store` üzerinde kapsamlı `switch` yazdıysanız `.test` ve `.promotional` için dal (ya da `default`) ekleyin.
- `MonaryoError.Code(rawValue:)` artık bilinmeyen kodlar için de değer döndürür (yalnız boş metinde `nil`); kodun
  bu SDK sürümünce bilinip bilinmediğini `error.knownCode` ile denetleyin.
- Doğrulama sonucu türü StoreKit'in genel `VerificationResult<T>` türüyle çakışmaması için
  `CustomerInfo.VerificationResult` olarak iç içe tanımlıdır; StoreKit ve MonaryoSwift'i birlikte içe aktaran
  dosyalarda değişiklik gerekmez.

## [1.0.0] - 2026-12-01

### Added

- Monaryo SDK sözleşmesi v1 (`contracts/sdk-v1.md`) ile tam uyumlu ilk sürüm; iOS 15+ / macOS 12+, StoreKit 2,
  dış bağımlılık yok, Swift 6 strict concurrency.
- `Monaryo.configure(apiKey:appUserID:baseURL:)`: `msk_` anahtarlarını reddeder; kimlik verilmezse kalıcı
  `$anon:<uuid>` kimliği üretir.
- `customerInfo(forceRefresh:)`: 5 dakikalık cihaz önbelleği, ağ ya da sunucu geçici olarak erişilemezse önbellekten
  dönüş; `customerInfoStream` (`AsyncStream`) dinleyicisi.
- `offerings()`: teklifleri StoreKit ürünleriyle eşleştirir, mağazada olmayan paketleri atlar; deney ataması için
  `country` ve `appVersion` gönderir, son yanıtı (paywall belgesiyle) önbelleğe alır.
- `purchase(package:)`: `POST /sdk/v1/purchases` doğrulaması, `Transaction.finish()` yalnız Monaryo 200 döndükten
  sonra; iptal ve onay bekleyen ödeme için ayrı hatalar. `Transaction.updates` dinlenir.
- `restorePurchases()`, `logIn(_:)` ve `logOut()`.
- Öznitelikler: `setAttributes(_:)` ve `setEmail`, `setDisplayName`, `setPhoneNumber`, `setPushToken`,
  `setAttConsentStatus`, `setAdvertisingId` kısayolları; istemci tarafı doğrulama.
- Yerel paywall: SwiftUI `PaywallView(offering:)`, UIKit `PaywallViewController(offering:)`; yerel ayar ve RTL,
  açık/koyu tema, erişilebilirlik; `paywall_impression`, `paywall_close`, `purchase_started` olayları ve çevrimdışı
  olay kuyruğu (en çok 100 olay).
- Tip güvenli `MonaryoError` (`code`, `status`, `traceId`, `fields`); 429/502/503/504 için üstel geri çekilmeyle en
  çok 3 deneme.
