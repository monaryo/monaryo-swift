# Changelog

Notable changes to MonaryoSwift are recorded in this file.
The format follows [Keep a Changelog 1.1.0](https://keepachangelog.com/en/1.1.0/); versions are numbered with
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.4.2] - 2026-12-19

### Added

- `MonaryoFlow.rawDocument`: the flow document as the server sent it (`JSONValue`); unknown fields are kept.

### Fixed

- A purchase the server definitively rejected (a 4xx other than 408 and 429) is no longer sent again on every launch; the device keeps it
  as rejected for 7 days and then tries once more. The user's payment stays with the store.

## [1.4.1] - 2026-12-19

### Added

- Customer Center texts in 30 languages: tr, en, de, fr, es, pt, it, ar, ru, ja, he, nl, pl, uk, ro, cs, hu, el, bg, sv, da, nb, fi, zh, ko, hi, id, vi, th, az. Previously only Turkish and English.
  The region is dropped and languages missing from the SDK fall back to English; text overrides work as before.
- New `error.message` key in `CustomerCenterOptions.stringKeys`: the description shown when the details cannot be loaded.

### Fixed

- Error messages shown to users on the built-in screens (purchase, restore, a paywall that cannot be drawn, Customer Center loading) follow the
  device language; previously they were only in Turkish. `MonaryoError` codes and `localizedDescription` are unchanged.
- Customer Center is laid out right to left in Arabic and Hebrew regardless of the app's own direction.

## [1.4.0] - 2026-12-17

### Added

- Provisional access while the server is unreachable (contract 7.7): if a purchase cannot be reported because of a network error or `5xx`, the
  transaction the store verified on the device opens the entitlement provisionally for at most 3 days. `EntitlementInfo.isProvisional` and
  `CustomerInfo.hasProvisionalEntitlements` report it; when the server is back the transaction is sent and the server's answer applies.
  `offlinePurchaseAccess` turns it on or off.
- Apple Ads source (contract 3.15): `collectAppleAdsAttribution()` sends the AdServices token and the server writes the campaign IDs into the customer's
  attributes. It is collected only when called. If no token can be obtained the error is `apple_ads_unavailable`.
- Web purchase link (contract 3.16): `redeemWebPurchase(…)` takes the code of a buyer who paid without an identity, or the URL that opens the app, and
  attaches the purchase to the current user. New error codes: `redemption_code_invalid`, `redemption_code_expired`, `redemption_code_used`.
- `insufficient_funds` failure reason constant (contract 7.5): the reason the Android SDK reports for insufficient funds.
- Customer Center cancel and refund flow (contract 3.14): when turned on in the console, the "Cancel subscription" and "Request a
  refund" actions show an optional reason survey, an offer that fits the reason and then the store's screen. Every step can be skipped to
  go straight to the store; if the settings cannot be read within 3 seconds the store opens without waiting. When the flow is off the
  screen does not change.
  Offers: promotional, win-back (iOS 18+), plan change, support, message and timed access. The new texts can be changed with `stringKeys`.
- `Monaryo.deferStoreMessages()` and `Monaryo.showStoreMessages(_:)` (iOS 16+): hold back App Store messages (billing issue, price increase
  consent, win-back) and show them at a suitable moment. If they are not called, StoreKit shows the messages itself.
- Purchase failure reasons (contract 7.5): `MonaryoError.failureReason` and `MonaryoError.storeCode`; constants under
  `MonaryoError.FailureReason`. `StoreKitError` and `Product.PurchaseError` cases map to the shared reasons
  (e.g. `network_error`, `billing_unavailable`, `product_not_available`, `offer_invalid`). `code` does not change: StoreKit errors
  keep the `store_error` code and the `MonaryoError.store` case.
- Purchase attempt events (contract 3.6.1): the SDK itself queues the outcome of `purchase`, offer purchases, `changeSubscription`,
  the built-in paywall and `restorePurchases` (`purchase_completed`, `purchase_cancelled`, `purchase_pending`, `purchase_failed`,
  `restore_completed`, `restore_failed`). Package, paywall, placement and experiment information is attached; when a pending
  payment completes later, `purchase_completed` is sent. Not sent in observer mode; sending events never affects the purchase
  result.
- Linking purchases to the subscriber (contract 7.6): every StoreKit purchase is made with an `appAccountToken` derived from the
  `appUserID`; the promotional offer signature request uses the same value. `Monaryo.appAccountToken(forAppUserID:)` is for apps
  in observer mode.
- Purchases started from the App Store: `PurchaseIntent.intents` is observed (iOS 16.4+ / macOS 14.4+). By default the SDK
  completes the purchase; it can be deferred with `configure(purchaseIntentHandler:)` and started later with `purchase(intent:)`
  (`StorePurchaseIntent`, `PurchaseIntentDecision`, `PurchaseIntentHandler`).
- `restorePurchases(syncWithAppStore:)`: optional `AppStore.sync()` (off by default; it may ask the user for a password).
- `Monaryo.logLevel` (`.none`, `.error`, `.warn`, `.info`, `.debug`; default `.warn`). SDK logs follow this level and contain no
  keys, tokens, JWS, user IDs or e-mail addresses.
- Paywall components: countdown, video, carousel and plan tabs (`PaywallComponent.countdown`, `.video`, `.carousel`, `.tabs`) and
  conditional visibility (`PaywallDocument.visibility`). No new dependency or permission. Apps with an exhaustive `switch` over
  `PaywallComponent` need to add the new cases.
- Custom variables: `Monaryo.setPaywallVariables(_:)` and `PaywallDocument.variables`; `{{custom.name}}` in texts.
- Exit offer: a paywall closed without a purchase is replaced in place by a second screen (`PaywallInfo.exitOffer`); its events
  carry `exitOffer: true`. `PaywallInfo.linkedOfferings` holds the offering used after the countdown ends.

### Changed

- Provisional access is on by default in the `informational` verification mode: a purchase that ended with `network_error` or `5xx` because the server
  was unreachable now succeeds when the conditions hold. Set `offlinePurchaseAccess` to `false` for the old behavior. It is off by default in `enforced` mode.
- `POST /sdk/v1/purchases` is tried up to 3 times with the same `Idempotency-Key` on a transient network error (timeout, lost
  connection, etc.).
- `Transaction.unfinished` is scanned at launch: transactions that could not be reported are sent to Monaryo and finished after a
  200 (not finished in observer mode).
- The `MonaryoError.store` description now carries the store code and a description free of personal data instead of StoreKit's
  raw dump.
- For promotional offers the `appAccountToken` is the value derived from the user, not a random one.

### Fixed

- An expired entitlement no longer stays open on a device that has been offline for a long time: if the cached entry is older
  than three days, entitlements whose `expiresAt` has passed are not active (contract section 7). In a newer entry the server's
  last result applies.

## [1.3.0] - 2026-12-14

### Added

- Onboarding flows (contract 3.13 and 7.4): `presentFlow(_:options:)`, `getFlow(_:)`, `FlowView`, `FlowViewController`, `FlowOptions`
  and `FlowResult`. The app asks for notification permission through `FlowOptions.onRequestNotifications`; unknown component types
  are skipped. Answer attributes are written by the server.
- `MonaryoError.Code.flowNotFound` (`flow_not_found`).
- Reserved subscriber attribute `$refundDataConsent` (consent to share data for Apple refund reviews): `SubscriberAttributeKey.refundDataConsent`.

## [1.2.0] - 2026-12-14

### Added

- `Store.amazon`: a subscription the user bought on Android through the Amazon Appstore appears with the right store name. Amazon purchases
  do not exist on iOS.
- Plan changes: `changeSubscription(to:)`. The App Store subscription group handles the change.
- Observer mode: `configure(observerMode:)`, `recordPurchase(_:presentedOfferingID:)`, `syncPurchases()`. The app keeps its own purchase
  code; the SDK does not finish, acknowledge or consume transactions.
- Placements: `offerings(placement:)`, `PlacementPaywallView` and `PaywallInfo.placement`; the cache is
  per placement and paywall events report the placement.
- Error codes: `observer_mode_enabled`, `observer_mode_required`, `transaction_not_found`.
- `trackPaywallEvent(_:offering:packageID:)` and `flushPaywallEvents()` for apps that draw their own paywall.
- `cachedCustomerInfo`: the last value on the device, without a network call.
- Web payments (contract 3.11): `Store.paddle`, `Store.iyzico`, `Store.isWeb` and the informational `Package.webProduct`
  (`WebProduct`). The SDK does not start web payments; purchases are made with StoreKit.
- Customer Center: if a web subscription has no management address, a text tells the user where to manage it
  (`manage.web_notice`, tr and en).

### Changed

- `Store` has new values: add them to `switch` statements that have no `default` case.

## [1.1.0] - 2026-12-12

### Added

- Signed response verification (trusted entitlements, contract 3.7): a 16-byte random `X-Monaryo-Nonce` on every
  attempt of `/sdk/v1/*` requests; the response signature is verified with CryptoKit `Curve25519.Signing` (Ed25519).
  - New defaulted parameters `configure(..., entitlementVerification:signingPublicKeys:useTestStore:)`
    (`EntitlementVerificationMode`: `.disabled`, `.informational` (default), `.enforced`).
  - `CustomerInfo.verification` (`CustomerInfo.VerificationResult`: `notRequested`, `verified`, `failed`);
    cached together with the result at the time it was saved.
  - Keys embedded in the app (`signingPublicKeys`) or keys fetched with `GET /sdk/v1/keys` and stored on the device;
    on an unknown key ID the keys are re-fetched (at most once per minute for the same ID).
- Offers (contract 3.8): `offers(productID:)`, `purchase(package:offer:)` (Apple promotional offer: server
  signature + `appAccountToken`, `promotionalOffer(_:compactJWS:)` when a JWS is present; win-back: iOS 18+ / macOS 15+) and
  `presentOfferCodeRedeemSheet()`. New `StoreOffer` model (extensible `StoreOffer.Kind`).
- Test Store (contract 3.9): with `useTestStore: true`, price-less Test Store products
  (`StoreProduct.isTestStoreProduct`, `StoreProduct.hasPrice`), purchasing via `POST /sdk/v1/test-store/purchases`
  and restore as a forced refresh from the server.
- Customer Center: SwiftUI `CustomerCenterView`, UIKit `CustomerCenterViewController` and `CustomerCenterOptions`
  (support email/URL, language, text overrides). Subscription management, restore, Apple refund request and
  support contact; Turkish/English texts, light/dark theme, Dynamic Type and VoiceOver.
- `MonaryoError.client(ClientError)`: a single, extensible path for new local errors. `ClientError.Code`
  values: `signature_verification_failed`, `offer_not_supported`, `offer_not_eligible`,
  `presentation_unavailable`.
- Server error codes: `invalid_nonce`, `offer_not_found`, `offer_not_eligible`, `test_store_disabled`.
- `SubscriptionInfo.storeIdentifier` (raw store value, e.g. `test`) and `SubscriptionInfo.isTestStore`.
- Read-only properties `Monaryo.entitlementVerification` and `Monaryo.usesTestStore`.
- Apple privacy manifest `PrivacyInfo.xcprivacy` (collected data types and `CA92.1` for `UserDefaults`), delivered to the
  app through the SwiftPM resource bundle.
- Game wallet (contract 3.10): `wallet()`, `walletTransactions(currency:limit:cursor:)` and
  `spendCurrency(_:amount:reference:idempotencyKey:)`; `Wallet`, `WalletBalance`, `WalletTransaction` (extensible
  `Reason`), `WalletTransactionPage`, `WalletOperation`. A spend sends the same `Idempotency-Key` on every automatic
  attempt (including network errors); the key is available as `MonaryoError.idempotencyKey`.
- Error codes: `insufficientBalance`, `idempotencyKeyReused`, `clientSpendDisabled`, `currencyNotFound`,
  `balanceLimitExceeded`; `ClientError.Code.validationFailed` / `.decodingFailed` and `ClientError.fields`.
- In `.enforced` mode a `429`/`5xx` response whose signature cannot be verified becomes a transient server error without its
  body being read (contract 3.7.3); every other status still requires a valid signature.

### Changed

- SDK header `X-Monaryo-SDK: swift/1.1.0`.
- `MonaryoError.Code` is no longer an `enum` but an extensible `RawRepresentable` struct. Constants such as
  `.invalidApiKey`, `knownCode == .rateLimited` comparisons and `case .invalidApiKey?` patterns keep working as before.
- The paywall shows only the period in the price line for products without a price (Test Store).
- `test` (Test Store) and `promotional` (promotional entitlement granted by the server) were added to the `Store` enum;
  in 1.0.0 these values were decoded as `unknown`.
- For purchases with an offer, the product's list price (`priceMicros`/`currency`) is not written to the
  `POST /sdk/v1/purchases` body; the amount paid differs because of the offer.

### Fixed

- A paywall placeholder with an empty value (e.g. `{{price}}` for a priceless Test Store product) is now removed
  together with its adjacent separator, so the button no longer shows a dangling "/ year". Same rule as the JS SDK.
- Paywall events (`paywall_impression`, `purchase_started`, `paywall_close`) are now always queued in the order they
  occur.

### Migration notes (1.0.0 → 1.1.0)

- Source compatibility: existing `configure(apiKey:appUserID:baseURL:)` calls compile unchanged. Because the default mode
  is `informational`, entitlements are returned even if the signature cannot be verified; track the result with
  `CustomerInfo.verification`.
- If you wrote an exhaustive `switch` on `MonaryoError` without a `default` branch, add a branch for the new
  `case .client` (or use `default`). An exhaustive `switch` on `MonaryoError.Code` also needs `default`.
  From now on new errors will be added as `ClientError.Code` / `MonaryoError.Code` values rather than as new `case`s;
  always use `default` so your `switch` statements do not break in minor releases.
- If you wrote an exhaustive `switch` on `Store`, add branches for `.test` and `.promotional` (or `default`).
- `MonaryoError.Code(rawValue:)` now returns a value for unknown codes too (`nil` only for an empty string); check
  whether the code is known to this SDK version with `error.knownCode`.
- The verification result type is nested as `CustomerInfo.VerificationResult` so that it does not clash with
  StoreKit's generic `VerificationResult<T>` type; files that import both StoreKit and MonaryoSwift need no
  changes.

## [1.0.0] - 2026-12-01

### Added

- First release fully compliant with Monaryo SDK contract v1 (`contracts/sdk-v1.md`); iOS 15+ / macOS 12+, StoreKit 2,
  no external dependencies, Swift 6 strict concurrency.
- `Monaryo.configure(apiKey:appUserID:baseURL:)`: rejects `msk_` keys; generates a persistent
  `$anon:<uuid>` ID when no ID is given.
- `customerInfo(forceRefresh:)`: 5-minute on-device cache, falls back to the cache when the network or server is
  temporarily unreachable; `customerInfoStream` (`AsyncStream`) listener.
- `offerings()`: matches offerings with StoreKit products, skips packages not available in the store; sends
  `country` and `appVersion` for experiment assignment, caches the last response (with the paywall document).
- `purchase(package:)`: `POST /sdk/v1/purchases` verification, `Transaction.finish()` only after Monaryo returns
  200; separate errors for cancellation and pending payments. `Transaction.updates` is observed.
- `restorePurchases()`, `logIn(_:)` and `logOut()`.
- Attributes: `setAttributes(_:)` and the `setEmail`, `setDisplayName`, `setPhoneNumber`, `setPushToken`,
  `setAttConsentStatus`, `setAdvertisingId` shortcuts; client-side validation.
- Native paywall: SwiftUI `PaywallView(offering:)`, UIKit `PaywallViewController(offering:)`; locale and RTL,
  light/dark theme, accessibility; `paywall_impression`, `paywall_close`, `purchase_started` events and an offline
  event queue (up to 100 events).
- Type-safe `MonaryoError` (`code`, `status`, `traceId`, `fields`); up to 3 attempts with exponential backoff for
  429/502/503/504.
