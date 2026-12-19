# MonaryoSwift

Turkish: [README.md](README.md)

The iOS and macOS SDK for Monaryo subscriptions and in-app purchases. It is built on StoreKit 2, has no external dependencies and compiles without warnings under Swift 6 strict concurrency.

- Platforms: iOS 15+, macOS 12+
- Swift 6.0+ (Xcode 16+)
- Contract: `contracts/sdk-v1.md`
- Version: 1.4.2 (changes and migration notes: [CHANGELOG.en.md](CHANGELOG.en.md)).

## Installation (Swift Package Manager)

### Xcode

1. Open **File → Add Package Dependencies…**.
2. Enter the address of the package repository and add the `MonaryoSwift` product to your app target.

### Package.swift

```swift
dependencies: [
    .package(url: "<address of the MonaryoSwift repository>", from: "1.4.2"),
],
targets: [
    .target(
        name: "MyApp",
        dependencies: [.product(name: "MonaryoSwift", package: "MonaryoSwift")]
    ),
]
```

To use it locally inside the monorepo, you can also write `.package(path: "../sdks/swift")`.

## Configuration

Configure once, as soon as the app launches. Use only the **public** (`mpk_`) key; a secret key (`msk_`) must never be embedded in an app, and the SDK rejects it.

```swift
import MonaryoSwift
import SwiftUI

@main
struct MyApp: App {
    init() {
        do {
            try Monaryo.configure(apiKey: "mpk_live_xxxxxxxx")
        } catch {
            assertionFailure("Monaryo could not be configured: \(error)")
        }
    }

    var body: some Scene {
        WindowGroup { ContentView() }
    }
}
```

Parameters:

| Parameter | Description |
|---|---|
| `apiKey` | Public key (`mpk_`). The key determines the environment (sandbox/production). |
| `appUserID` | Optional. Your own user ID (1–128 characters, `A-Z a-z 0-9 . _ : @ -`). If omitted, a `$anon:<uuid>` identity stored persistently on the device is used. |
| `baseURL` | Optional. Defaults to `https://api.monaryo.com`. For local development, `http://localhost:8080`. |
| `entitlementVerification` | Optional (1.1.0). Response signature verification mode: `.disabled`, `.informational` (default), `.enforced`. See [Signed response verification](#signed-response-verification). |
| `signingPublicKeys` | Optional (1.1.0). Ed25519 public keys embedded in the app (32 bytes, standard base64). If omitted, the key is fetched from `GET /sdk/v1/keys` and stored on the device. |
| `offlinePurchaseAccess` | Optional. Provisional access while the server is unreachable. If omitted, it is on in `.informational` mode and off in `.enforced` mode. |
| `useTestStore` | Optional (1.1.0). If `true`, the real store is never called; purchases are written to the Monaryo Test Store. See [Test Store](#test-store). |
| `purchaseIntentHandler` | Optional (1.4.0). Called so you can defer a purchase started from the App Store. See [Purchases started from the App Store](#purchases-started-from-the-app-store). |

After `configure` has been called, the SDK is available as `Monaryo.shared`. Using `Monaryo.shared` before calling `configure` is a programming error; if you are not sure, check `Monaryo.isConfigured`.

## Usage examples

### Checking entitlements

```swift
let info = try await Monaryo.shared.customerInfo()
if info.isEntitlementActive("premium") {
    // Unlock the premium content
}
```

The last successful response is cached on the device. If the cache is fresher than 5 minutes, no network request is made; if the network or the server is temporarily unreachable, the last cached value is returned. To get fresh information from the server, use `customerInfo(forceRefresh: true)`.

### Listening for changes

```swift
Task {
    for await info in Monaryo.shared.customerInfoStream {
        isPremium = info.isEntitlementActive("premium")
    }
}
```

The stream delivers the last known value immediately, then produces a new value every time the content changes (purchase, restore, renewal, log in/log out).

### Sales screen

```swift
let offerings = try await Monaryo.shared.offerings()
if let offering = offerings.current {
    for package in offering.availablePackages {
        print(package.identifier, package.storeProduct.localizedTitle, package.localizedPriceString)
    }
}
```

Prices come from StoreKit on the device (`Package.product` is the StoreKit 2 `Product` value). Packages that cannot be found in the App Store are not included in the list.

### Native paywall

A paywall designed and published in the console arrives in the offering's `paywall` field and is drawn natively with SwiftUI components (no web view is used).

```swift
struct PremiumGate: View {
    @State private var offering: Offering?
    @State private var isPaywallPresented = false

    var body: some View {
        Button("Go Premium") { isPaywallPresented = true }
            .task { offering = try? await Monaryo.shared.offerings().current }
            .sheet(isPresented: $isPaywallPresented) {
                if let offering {
                    PaywallView(
                        offering: offering,
                        onPurchaseCompleted: { info in
                            isPaywallPresented = !info.isEntitlementActive("premium")
                        },
                        onRestoreCompleted: { info in
                            if info.isEntitlementActive("premium") { isPaywallPresented = false }
                        },
                        onDismiss: { isPaywallPresented = false }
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

- Before showing it, check with `try offering.validatePaywall()` that the paywall can be drawn. If the offering has no paywall or none of the packages can be found in the store, `MonaryoError.paywallUnavailable` is returned; if the document's `schemaVersion` is higher than the SDK supports, `MonaryoError.unsupportedPaywallSchema`. In that case show your own sales screen. `offering.paywall?.isSupported` is a quick check.
- The price, period, monthly equivalent and trial length are localized from the StoreKit product and placed into the `{{price}}`, `{{period}}`, `{{pricePerMonth}}`, `{{trialDays}}` and `{{productName}}` placeholders. The free trial is shown only to eligible users, and the CTA then uses the `trialTextKey` text.
- The CTA runs the `purchase(package:)` flow and "Restore purchases" runs `restorePurchases()`; while an operation is in progress the buttons are disabled and a progress indicator is shown. The Terms and Privacy links open in the system browser.
- If `onPurchaseCompleted` is not given, the paywall closes itself after a purchase. `onDismiss` is called when the paywall closes itself.
- The locale is selected from the device language (full tag → language → the document's default; missing texts are filled in from the default language). In languages such as Arabic, Persian and Hebrew the layout is drawn right to left; the light/dark theme follows the device setting.
- Accessibility: texts follow Dynamic Type, package options report their selected state to VoiceOver, and images without an `altKey` are treated as decorative.
- Countdown, video, carousel and plan tabs (1.4.0): a duration timer starts on the first view, is stored on the device and never restarts after it ends; if the document asks for it, packages, purchases and events move to another offering. Muted video starts by itself; video with sound, Reduce Motion and Low Data Mode wait for a tap, and the cover stays if the video cannot be played. The carousel stops advancing by itself once the user touches it, and never does so while Reduce Motion or VoiceOver is on.
- Visibility conditions (1.4.0): components can be hidden by trial, package, tab, platform (`ios`, `macos`), language, country (the one sent in the offerings request), countdown and custom variables. Unknown components are skipped and unknown conditions count as not met.
- Exit offer (1.4.0): if one is set in the console, leaving without a purchase through the close button replaces the paywall in place with a second screen; `onDismiss` is called when that screen closes. The frequency limit is kept on the device and events of the second screen carry `exitOffer: true`. It is not shown after a purchase, after a restore that unlocks an entitlement, or when the sheet is dismissed by swiping down.
- Events: `paywall_impression` is sent when the paywall appears, `paywall_close` when it is closed without a purchase and `purchase_started` when the CTA is tapped, all through `POST /sdk/v1/events`. Without a network, events are queued on the device (at most 100; when the queue is full the oldest is dropped) and sent again with the same ID when the network returns.
- `offerings()` adds the device region (`country`) and the app version (`appVersion`) to the request; the experiment assignment is based on them (`offerings.experiment`). The last successful response is stored together with the paywall document; without a network, offerings and the paywall come from the cache.

Provide the values of `{{custom.name}}` placeholders before showing the paywall; the document's default text is used for the others. Values are plain text (at most 200 characters), kept in memory only, never sent to the server, and cleared by `logOut()`:

```swift
Monaryo.shared.setPaywallVariables(["firstName": "Ada", "plan": "pro"])
```

If you draw your own sales screen, report the paywall events yourself (no event is created if the offering has no paywall):

```swift
try await Monaryo.shared.trackPaywallEvent(.impression, offering: offering)
try await Monaryo.shared.trackPaywallEvent(.purchaseStarted, offering: offering, packageID: package.identifier)
try await Monaryo.shared.trackPaywallEvent(.close, offering: offering)
```

### Purchasing

```swift
do {
    let result = try await Monaryo.shared.purchase(package: package)
    if result.customerInfo.isEntitlementActive("premium") {
        // Thank-you screen
    }
} catch MonaryoError.purchaseCancelled {
    // The user changed their mind; do not show an error
} catch MonaryoError.paymentPending {
    // Awaiting approval (e.g. Ask to Buy)
} catch let error as MonaryoError {
    print(error.code, error.status ?? 0, error.traceId ?? "-")
}
```

The SDK has Monaryo verify the transaction through `POST /sdk/v1/purchases` and calls `Transaction.finish()` **only after Monaryo returns 200**. If verification fails, the transaction is not finished; StoreKit delivers it again on the next launch and the SDK retries. Every request sends the transaction ID as the `Idempotency-Key`, so retries do not create duplicate records.

While the app is open, `Transaction.updates` is observed; renewals, Family Sharing and purchases completed outside the app are reported to Monaryo automatically.

As of 1.4.0:

- **Attempt events (contract 3.6.1):** the SDK itself reports the outcome of `purchase`, offer purchases, `changeSubscription`, the built-in paywall and `restorePurchases`: `purchase_completed`, `purchase_cancelled`, `purchase_pending`, `purchase_failed`, `restore_completed`, `restore_failed`. The package's offering, paywall, placement and experiment are attached; `store` is `apple`, or `test` in the Test Store. Events share the offline queue used by paywall events and never affect the purchase result. When a pending payment completes later, `purchase_completed` is sent as well. Nothing is sent in observer mode.
- **Linking to the subscriber (contract 7.6):** every purchase is made with an `appAccountToken` derived from the `appUserID`, so purchases completed outside the app (offer codes, pending payments) are written to the right subscriber by the store notification. In observer mode, get the same value from `Monaryo.appAccountToken(forAppUserID:)` and pass it to your own purchase.
- **Robustness:** `POST /sdk/v1/purchases` is tried up to 3 times with the same `Idempotency-Key` on a transient network error (timeout, lost connection). `Transaction.unfinished` is scanned at launch; transactions that could not be reported in an earlier session are sent to Monaryo and finished after a 200 (not finished in observer mode).

### Restoring purchases

```swift
let info = try await Monaryo.shared.restorePurchases()
```

All valid transactions on the device (`Transaction.currentEntitlements`) are sent to Monaryo one by one and the up-to-date `CustomerInfo` is returned.

If an expected purchase is missing on the device you can sync with the App Store first (1.4.0). `AppStore.sync()` may ask the user for their App Store account password, so it is off by default; use it only when the user taps a "restore" button. If the user dismisses the password prompt, `purchaseCancelled` is thrown.

```swift
let info = try await Monaryo.shared.restorePurchases(syncWithAppStore: true)
```

### Purchases started from the App Store

When a user taps a promoted in-app purchase or a win-back offer on the App Store product page, StoreKit delivers a `PurchaseIntent` (iOS 16.4+ / macOS 14.4+; 1.4.0). The SDK listens for it and by default completes the purchase right away, verifies it with Monaryo and reports it through `customerInfoStream`; you do not need to write any code.

To defer the purchase to a suitable moment (after sign-in, after onboarding):

```swift
try Monaryo.configure(apiKey: "mpk_live_xxxxxxxx", purchaseIntentHandler: { intent in
    await AppState.shared.hold(intent)   // StorePurchaseIntent: productIdentifier, storeProduct
    return .deferPurchase                // .purchaseNow: the SDK purchases immediately
})

// At a suitable moment:
let result = try await Monaryo.shared.purchase(intent: intent)
```

The SDK does not listen for these purchases in observer mode or in the Test Store. Older systems have no `PurchaseIntent`; this flow does not run there.

### Log in and log out

```swift
// Link the anonymous user to your own account
let result = try await Monaryo.shared.logIn("user_42")
print(result.created) // Was a new subscriber created with this ID?

// Log out: a new anonymous identity is generated
try await Monaryo.shared.logOut()
```

### Web purchase link (redemption code)

A buyer who pays through a purchase link without an identity sees a single-use code and a button that opens your app on the payment result
page. The button's URL carries the code in the `monaryo_code` parameter. Pass the URL or the code to `redeemWebPurchase`; the purchase is attached to
the current user:

```swift
// The URL that opens the app (SwiftUI)
.onOpenURL { url in
    guard url.absoluteString.contains("monaryo_code=") else { return }
    Task { try await Monaryo.shared.redeemWebPurchase(url.absoluteString) }
}

// The code typed by the buyer
let info = try await Monaryo.shared.redeemWebPurchase("ABCD-EFGH-JKMN-PQRS")
```

- The code is valid for 60 minutes; once it expires (`redemption_code_expired`) the buyer reloads the payment result page and gets a new one.
- A wrong code gives `redemption_code_invalid`, a purchase attached to another user gives `redemption_code_used`, and repeated attempts give
  `rate_limited`. A value without a code is rejected with `validation_failed` before any request is sent.
- Sending the same code again for the same user is harmless. If users sign in, call `logIn` first and `redeemWebPurchase` after it.

Details: [contract 3.16](https://github.com/monaryo/monaryo/blob/main/contracts/sdk-v1.en.md).

### Game wallet (virtual currency)

```swift
let wallet = try await Monaryo.shared.wallet()
for item in wallet.balances { print(item.name, item.balance) }

do {
    let result = try await Monaryo.shared.spendCurrency("gems", amount: 50, reference: "sword_of_dawn")
    print(result.balance) // balance after the spend
} catch let error as MonaryoError where error.knownCode == .insufficientBalance {
    showGemStore()
} catch let error as MonaryoError {
    pendingKey = error.idempotencyKey // if the outcome is unknown, retry with the same key
}

var page = try await Monaryo.shared.walletTransactions(currency: "gems", limit: 50)
if let cursor = page.nextCursor {
    page = try await Monaryo.shared.walletTransactions(currency: "gems", limit: 50, cursor: cursor)
}
```

- Balances are not cached; without a network an error is returned. After a purchase, call `wallet()` again in the purchase result or in a `CustomerInfo` listener.
- `spendCurrency` generates an `Idempotency-Key` for every call and sends the same one in automatic retries on `429`/`502`/`503`/`504` and network errors. A spend is not queued offline; the only balance to show is the server's response.
- If the outcome is unknown, repeat the same input with `MonaryoError.idempotencyKey` and **without changing the identity** (on the server the key is bound to the subscriber identity); the spend is applied at most once.
- The amount is an integer from 1 to 1,000,000,000; invalid input is rejected with `validation_failed` without sending a request. Server codes: `insufficient_balance`, `client_spend_disabled`, `currency_not_found`, `idempotency_key_reused`, `balance_limit_exceeded`.
- `reason` is an open set: `purchase`, `grant`, `spend`, `refund`, `adjustment`, `expire`; an unknown value is kept as is. The result of the response signature check is in the `verification` field.
- The `CancellationError` thrown when a `Task` is cancelled does not carry the key; in flows that can be cancelled, pass your own `idempotencyKey`.

### Attributes

```swift
let result = try await Monaryo.shared.setAttributes([
    "$email": "ada@example.com",
    "favorite_team": "Chicago Bulls",
    "plan_hint": nil, // nil deletes
])
print(result.updated, result.deleted, result.ignored)

try await Monaryo.shared.setDisplayName("Ada")
try await Monaryo.shared.setPushToken(deviceToken)          // $apnsTokens (Data or a hexadecimal string)
try await Monaryo.shared.setAttConsentStatus(.authorized)   // $attConsentStatus
try await Monaryo.shared.setAttributes(["$refundDataConsent": "true"]) // consent to share data for Apple refund reviews
try await Monaryo.shared.setAdvertisingId(idfa)             // $idfa
```

The call makes a `POST /sdk/v1/subscribers/{id}/attributes` request for the current identity (which may be anonymous). Shortcuts: `setEmail`, `setDisplayName`, `setPhoneNumber`, `setPushToken`, `setAttConsentStatus`, `setAdvertisingId`. `$` keys that are not in the reserved list (including `$ip`; the SDK does not send `$ip`), keys that do not match the `^[A-Za-z][A-Za-z0-9_.-]{0,39}$` pattern, values longer than 500 characters and calls with more than 50 keys (or none) are rejected with `MonaryoError.invalidAttributes(fields:)` (code `validation_failed`) without sending a request.

### Changing plans (upgrade and downgrade)

```swift
let result = try await Monaryo.shared.changeSubscription(to: annualPackage)
```

The App Store handles the change: when the old and the new product are in the same subscription group, an upgrade takes
effect immediately and a downgrade at the end of the period; in different groups both subscriptions stay active. The call
starts the same flow as `purchase(package:)`; Google Play's replacement modes have no equivalent here.

### Observer mode

To keep your own purchase code and use Monaryo only for recording, entitlements and reporting:

```swift
try Monaryo.configure(apiKey: "mpk_…", observerMode: true)

// StoreKit 2
let result = try await product.purchase()
try await Monaryo.shared.recordPurchase(result, presentedOfferingID: "default")
// … then your app calls transaction.finish().

// StoreKit 1: in paymentQueue(_:updatedTransactions:), before finishTransaction
try await Monaryo.shared.recordPurchase(skPaymentTransaction)
```

- The SDK does not finish, acknowledge or consume transactions, and the server leaves the Play acknowledgement to you. Play
  refunds purchases that are not acknowledged within three days.
- Finish or consume a consumable **after** `recordPurchase` has succeeded; a finished consumable can no longer be found on the device.
- Call `syncPurchases()` once on the first launch of this version to bring in existing subscribers.
- Purchases, plan changes and the ready-made paywall fail with `observer_mode_enabled`. `recordPurchase` fails with
  `observer_mode_required` when the mode is off. `observerMode` cannot be combined with `useTestStore`.

### Placements

Choose in the console which offering and paywall each part of your app shows (for example onboarding or settings):

```swift
let offerings = try await Monaryo.shared.offerings(placement: "onboarding")

// or directly:
PlacementPaywallView(placement: "onboarding", onDismiss: { showPaywall = false })
```

The current offering is the one assigned to that placement in the console. The last successful response is stored per placement
(at most 20) and used offline; a placement without a cached response does not fall back to the general offering. Paywall events
are reported with the placement. Calls without a placement work as before.

### Onboarding flows

Shows the onboarding flow published in the console (`contracts/flow-v1.json`) full screen (1.3.0, iOS):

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
    // flow_not_found, network_error …: the app continues with its own first screen
}

// To draw it inside a SwiftUI tree:
let flow = try await Monaryo.shared.getFlow("onboarding")
FlowView(flow: flow) { result in onboarded = true }
// 1.4.2: flow.rawDocument gives the document as the server sent it (JSONValue), for your own view.
```

The SDK sends the screen and answer events (`flow_viewed`, `flow_screen_viewed`, `flow_answer`, `flow_completed`, `flow_dismissed`).
When a question defines an attribute key, the server stores the answer as a subscriber attribute; no separate `setAttributes` call is needed.
The SDK never asks for notification permission: the flow's `requestNotifications` action calls `FlowOptions.onRequestNotifications`, and without it the flow continues right away.
Component types the SDK does not know are skipped; the `showPaywall` action opens the placement's paywall.
Download and rendering errors are thrown (`flow_not_found`, `network_error`, `decoding_failed`; `presentation_unavailable`
when there is no active window). `FlowViewController` covers UIKit; without `onOpenURL`, links open in the system browser.

### Signed response verification

Monaryo signs `/sdk/v1/*` responses with Ed25519 (contract 3.7). The SDK adds a random 16-byte `X-Monaryo-Nonce` to every request and verifies the response's signature, time (±5 min) and nonce with CryptoKit. This proves that the entitlements were not modified on the network (MITM, fake server, proxy) and that an old response was not replayed.

```swift
try Monaryo.configure(
    apiKey: "mpk_live_xxxxxxxx",
    entitlementVerification: .enforced,
    signingPublicKeys: ["<publicKey from the GET /sdk/v1/keys response>"] // optional
)

let info = try await Monaryo.shared.customerInfo()
switch info.verification {
case .verified: break                 // the signature is valid
case .failed: print("The response could not be verified")
case .notRequested: break             // disabled mode or a cache from before 1.1.0
}
```

- `.informational` (default): the result is written to the `CustomerInfo.verification` field and entitlements are still returned.
- `.enforced`: a response that cannot be verified is rejected with `MonaryoError.client` (`code == "signature_verification_failed"`) and the cache is not updated; this applies to all `/sdk/v1` responses, including offers and `offerings()`. Unsigned `429`/`5xx` responses (for example a proxy's `503`) remain server errors, so that the trusted cache can be used as a fallback.
- `.disabled`: no nonce is sent and the result is `notRequested`.
- Key: if `signingPublicKeys` is given, only those keys are used. Otherwise the key is fetched from `GET /sdk/v1/keys` on first use and stored on the device (TOFU); if the key ID changes (rotation), the endpoint is read again (at most once a minute for the same ID).
- A `CustomerInfo` returned from the cache carries the verification result from the moment it was stored.

### Provisional access while the server is unreachable

If the Monaryo server is unreachable when a purchase completes (network error or `5xx`), the SDK verifies the App Store transaction on the
device and opens the entitlement provisionally. `purchase` does not fail, and `isProvisional` is `true` on the entitlement: verified on the device, not yet
confirmed by the server.

```swift
try Monaryo.configure(apiKey: "mpk_live_xxxxxxxx", offlinePurchaseAccess: true) // false: off

if info.hasProvisionalEntitlements { showPendingNote() } // a "your purchase is being confirmed" note
```

- **Duration:** at most 3 days; earlier if the product's access period or the store expiration is earlier. `expiresAt` shows that moment.
- **When the server is back** the transaction is sent automatically and the server's answer applies. If the server rejects it or the store reports a
  refund, the entitlement closes at once.
- **It does not open** on an explicit rejection (`4xx`), for a pending payment, a refund, a consumable, another user's transaction, mixed
  test/live environments, or when the product-to-entitlement map never reached the device. The map arrives signed when offerings are read.
- **Default:** on in `informational` mode, off in `enforced` mode. `enforced` trusts only entitlements signed by the server; pass `true` if you want
  provisional access. It is always off in `disabled` mode, in observer mode and in the Test Store.
- `verification` is never `verified` while provisional access is open. For content you unlock on your own server, check the entitlement on the server: a provisional
  entitlement does not appear there.
- Restoring purchases and wallet balances are out of scope; both need a server response.
- Transactions from local StoreKit testing in Xcode do not open provisional access; test with a Sandbox account.

All rules: [contract 7.7](https://github.com/monaryo/monaryo/blob/main/contracts/sdk-v1.en.md).

### Apple Ads source

Writes the Apple Ads campaign that a download came from into the customer record. It runs only when you call it; the SDK never collects a token on its own.

```swift
let status = try await Monaryo.shared.collectAppleAdsAttribution() // .pending, .attributed, .notAttributed, .unknown
```

- Call it once on first launch. The result is usually written on the server within seconds; once it is known, Apple is not asked again for that customer.
- The customer's `$appleAds…` attributes show campaign, ad group, keyword and ad **IDs**; they can be used in audiences and in the source
  breakdown. Names require a connected Apple Ads account, which this version does not support.
- App Tracking Transparency permission is not required; if it was granted, Apple also sends the interaction date. You declare the use of this data in your App
  Privacy answers.
- iOS 14.3 or macOS 11.1 is required. If no token can be obtained the error is `apple_ads_unavailable`.

Details: [contract 3.15](https://github.com/monaryo/monaryo/blob/main/contracts/sdk-v1.en.md).

### Offers

```swift
// The app's active offers and the user's eligibility (GET /sdk/v1/offers)
let offers = try await Monaryo.shared.offers(productID: package.storeProduct.productIdentifier)

if let offer = offers.first(where: { $0.store == .apple && $0.kind == .promotional && $0.isEligible }) {
    // Promotional: the SDK first gets the server signature (POST /sdk/v1/offers/sign), then purchases with the same appAccountToken
    let result = try await Monaryo.shared.purchase(package: package, offer: offer)
    print(result.customerInfo.activeEntitlements.keys)
}

// Win-back offer (iOS 18+ / macOS 15+): same call, no signature needed
// Offer code: not a purchase but the system code sheet
try await Monaryo.shared.presentOfferCodeRedeemSheet()
```

- `StoreOffer` fields: `store`, `kind` (`.promotional`, `.winBack`, `.offerCode`, `.developerOffer`; unknown kinds are preserved through `kind.rawValue`), `productID`, `offerIdentifier`, `displayName`, `isEligible`, `requiresSignature`, `code`, `redemptionURL`.
- For a promotional offer, StoreKit `promotionalOffer(_:compactJWS:)` is used if the signature response contains a JWS, otherwise the older `promotionalOffer(offerID:keyID:nonce:signature:timestamp:)`; the signature is not cached.
- For offer codes, Google offers, the Test Store and win-back offers before iOS 18, `purchase(package:offer:)` returns `offer_not_supported`. If the win-back offer does not exist on the StoreKit product, `offer_not_eligible` is returned. Server errors: `offer_not_found`, `offer_not_eligible`.
- `presentOfferCodeRedeemSheet()`: on iOS 16+ `AppStore.presentOfferCodeRedeemSheet(in:)`, on iOS 15 the StoreKit 1 code sheet, on macOS 15+ `presentOfferCodeRedeemSheet(from:)`; on macOS 12–14 `presentation_unavailable`. The transaction of a redeemed code is reported automatically through `Transaction.updates`.

### Test Store

For trying the purchase flow without a real store (simulator, CI, demo). Turn on the Test Store for the app in the console.

```swift
#if DEBUG
try Monaryo.configure(apiKey: "mpk_test_xxxxxxxx", useTestStore: true)
#endif

let package = try await Monaryo.shared.offerings().current?.annual
// package.storeProduct.isTestStoreProduct == true, hasPrice == false, localizedTitle == product ID
let result = try await Monaryo.shared.purchase(package: package!) // POST /sdk/v1/test-store/purchases
```

- Products have no price: `price` is 0, `localizedPriceString` is empty and `currencyCode` is `nil`; the period is derived from the package ID (`$annual` → 1 year …). The product ID is the Apple ID or, if there is none, the part of the Google ID before `:`.
- The purchase is made through `POST /sdk/v1/test-store/purchases`, `CustomerInfo` is updated and listeners are notified. `restorePurchases()` forces a refresh of the information from the server. StoreKit and `Transaction.updates` are not used.
- If the Test Store is off, `test_store_disabled` is returned. Test transactions are always sandbox; renewals, cancellations and refunds are simulated from the console.

### Customer Center

A ready-made screen where subscribers can see and manage their purchases:

```swift
.sheet(isPresented: $isAccountPresented) {
    CustomerCenterView(
        options: CustomerCenterOptions(
            supportEmail: "support@example.com",        // or supportURL
            strings: ["title": "My account"]               // optional text override
        ),
        onRestoreCompleted: { info in isPremium = info.isEntitlementActive("premium") }
    )
}
```

UIKit:

```swift
present(CustomerCenterViewController(options: CustomerCenterOptions(supportEmail: "support@example.com")), animated: true)
```

- Active subscriptions and entitlements: status (active, grace period, payment failed, paused, expired, cancelled), renewal or expiry date (in the device locale), store and a Sandbox/Test badge. An empty state if there are no active purchases; progress while loading; "Try again" if an error occurs.
- Actions: **Manage subscription** (`AppStore.showManageSubscriptions(in:)` on iOS, falling back to `managementURL`; the Play subscriptions page for a Google subscription), **Restore purchases** (with a result message), **Request a refund** (for Apple subscriptions, `Transaction.beginRefundRequest(for:in:)` on the product's latest transaction), **Contact support** (`supportEmail` → a `mailto:` with the `appUserID` in the subject line, otherwise `supportURL`; hidden if neither is given).
- **Cancel and refund flow** (1.4.0): when turned on in the console (Purchase Setup → Customer center), **Cancel subscription** and **Request a refund** show an optional reason survey, an offer that fits the reason and the store's screen. The customer can go straight to the store at every step; if the settings cannot be read within 3 seconds the store opens without waiting. Apple's refund screen is available even when the flow is off.
- **App Store messages** (1.4.0, iOS 16+): StoreKit itself shows billing issue, price increase consent and win-back messages when the app comes to the foreground. Call `Monaryo.deferStoreMessages()` at launch to hold them back and `try Monaryo.showStoreMessages()` at a suitable moment to show them (only selected reasons: `showStoreMessages([.billingIssue])`).
- Texts are available in 30 languages (tr, en, de, fr, es, pt, it, ar, ru, ja, he, nl, pl, uk, ro, cs, hu, el, bg, sv, da, nb, fi, zh, ko, hi, id, vi, th, az). The device language is used, the region is dropped (`pt-BR` → `pt`) and unlisted languages fall back to English. Choose the language with `localeOverride` and override texts with the `CustomerCenterOptions.stringKeys` keys. In Arabic and Hebrew the screen is laid out right to left. The light/dark theme follows the device; Dynamic Type and VoiceOver are supported.

### Errors

All errors are of type `MonaryoError` and carry the `code`, `status` and `traceId` fields. For server errors, `knownCode` gives the type-safe equivalent of the contract code (`.invalidApiKey`, `.storeVerificationFailed`, `.productNotConfigured`, `.offerNotEligible`, `.testStoreDisabled` …) and `fields` gives the validation details. Share the `traceId` value when you open a support request.

Since 1.1.0, new local errors are carried by `MonaryoError.client(ClientError)` (`ClientError.Code`: `signatureVerificationFailed`, `offerNotSupported`, `offerNotEligible`, `presentationUnavailable`). `MonaryoError.Code` and `ClientError.Code` are extensible structs: **new errors may be added in minor releases; always use `default` in `switch` statements** and compare with `error.code` / `error.knownCode` where possible:

```swift
catch let error as MonaryoError {
    switch error.code {
    case "signature_verification_failed": showSecurityWarning()
    case MonaryoError.Code.offerNotEligible.rawValue: showOfferExpired()
    default: showPurchaseFailed()   // error.localizedDescription is for logs
    }
}
```

On `429`, `502`, `503` and `504` responses the SDK makes at most 3 attempts with exponential backoff; other `4xx` responses are not retried. The request timeout is 15 seconds.

#### Purchase failure reasons

As of 1.4.0 store errors carry two extra fields: `failureReason` (the same reason on every platform) and `storeCode` (the store's raw code, e.g. `StoreKitError.networkError`). `code` does not change: StoreKit errors keep the `store_error` code. The full table of reasons and its "what the app should do" column is in section 7.5 of the SDK contract (`contracts/sdk-v1.en.md`, "Purchase failure reasons"); the constants live under `MonaryoError.FailureReason`.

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
| `store_problem` | `StoreKitError.systemError`, `.unknown`, anything unknown |

```swift
catch let error as MonaryoError {
    switch error.failureReason {
    case MonaryoError.FailureReason.cancelled: break
    case MonaryoError.FailureReason.networkError: showRetry()
    case MonaryoError.FailureReason.billingUnavailable: showPaymentsDisabledHelp()
    default: showPurchaseFailed()   // attach error.storeCode to the support ticket
    }
}
```

`storeCode` and the error description contain no personal data.

### Log level

The SDK writes to the system log (`os.Logger`, subsystem `com.monaryo.sdk`). `Monaryo.logLevel` sets the verbosity (1.4.0): `.none`, `.error`, `.warn` (default), `.info`, `.debug`.

```swift
#if DEBUG
Monaryo.logLevel = .debug
#endif
```

Logs never contain the API key, tokens, JWS, user IDs or e-mail addresses; for errors only the code, HTTP status and `trace_id` are written.

## What to do in App Store Connect

1. **Agreements:** sign the **Paid Apps** agreement under *Business → Agreements* and complete the banking and tax information. Until this is done, products do not appear in StoreKit.
2. **Products:** create the subscription group and the subscriptions (or one-time products) in the *Monetization* section of your app. Enter a price, a localized name/description and a review screenshot for each product. Products must be at least in the **Ready to Submit** state.
3. **Monaryo mapping:** define the same product IDs (e.g. `com.acme.premium.annual`) in the Monaryo console, link them to entitlements and enter them as the `apple` product ID in the packages of your offerings. Make sure that the app's **bundle ID** in the console is exactly the same as in Xcode; otherwise verification returns `store_verification_failed`.
4. **In-app purchase key:** create a key under *Users and Access → Integrations → In-App Purchase* and upload the Issuer ID, the Key ID and the `.p8` file to the Apple store settings in the Monaryo console (do not put the key in source code).
5. **Server notifications:** in the app's *App Information → App Store Server Notifications* section, enter the Monaryo address as **Version 2**: `https://api.monaryo.com/stores/apple/{appId}/notifications` (`{appId}` is the app ID in the Monaryo console). Enter it separately for Production and Sandbox.
6. **Xcode:** add the **In-App Purchase** capability in the target's *Signing & Capabilities* tab.
7. **Testing:** during development, test with a StoreKit Configuration file or with **Sandbox** test accounts from App Store Connect. For sandbox transactions use the `mpk_` key of Monaryo's sandbox environment; if the environments do not match, `environment_mismatch` is returned.

## Privacy manifest

The package contains `PrivacyInfo.xcprivacy`; SwiftPM places the file in the app inside the `MonaryoSwift_MonaryoSwift.bundle` resource bundle, and
it appears in Xcode's **Generate Privacy Report** output. Declared:

| Data type (Apple name) | When | Purpose | Linked | Tracking |
|---|---|---|---|---|
| Purchase History | Purchases, restores and transaction updates | App Functionality, Analytics | Yes | No |
| User ID | `appUserId` on every request (anonymous IDs included) | App Functionality, Analytics | Yes | No |
| Product Interaction | Paywall impression, close, purchase-started and purchase attempt outcome events | Analytics | Yes | No |
| Other Data Types | Device region code, language and app version | App Functionality, Analytics | Yes | No |

Required reason API: only `UserDefaults` (`CA92.1`; the identity, the cache and the event queue are stored in the app's own domain).

The SDK does not collect email, name, phone, push token or advertising ID on its own. If you send such data with `setEmail`, `setDisplayName`,
`setPhoneNumber`, `setPushToken`, `setAdvertisingId` or `setAttributes`, you add it yourself to your App Store Connect
**App Privacy** answers and to your app's own `PrivacyInfo.xcprivacy` file. The advertising ID additionally requires
App Tracking Transparency permission.

## Testing

```bash
swift build
swift test
xcodebuild -scheme MonaryoSwift -destination 'generic/platform=iOS Simulator' build
```

The network layer is behind the `HTTPTransport` protocol and the store layer behind `StoreKitClient`; the unit tests run without StoreKit or a network.

## Known limitations

- Web payments (Stripe, Paddle, iyzico; contract 3.11) are not started by this SDK: digital products in a mobile app require the store's own purchase. Entitlements bought on the web are visible in `CustomerInfo` (`store`: `.stripe`, `.paddle`, `.iyzico`); for these subscriptions Customer Center shows "Web" as the store and says where to manage them. For the web, use `@monaryo/sdk`; never put the secret key (`msk_`) in the app.
- There is no Amazon Appstore on iOS or macOS, and this SDK does not buy from it. A subscription bought on Android through Amazon appears as `store: .amazon` and is managed in the Amazon account.
- Only Apple (StoreKit 2) is supported; StoreKit 1 is used only for the offer code sheet on iOS 15.
- Google offers (`developer_offer`) cannot be purchased on iOS/macOS; "Request a refund" in the Customer Center is shown only for Apple purchases.
- If no key is embedded (`signingPublicKeys`), the first key is trusted on first use (TOFU); for the strongest protection, embed the public key in the app.
- `restorePurchases()` does not call `AppStore.sync()` by default; it uses the `Transaction.currentEntitlements` that StoreKit 2 keeps on the device. Use `restorePurchases(syncWithAppStore: true)` to sync.
- Purchases started from the App Store (`PurchaseIntent`) work on iOS 16.4 / macOS 14.4 and later. In apps that draw their own paywall, the purchase attempt event carries the paywall information of the package's offering.
- The local price (`priceMicros`/`currency`) is not sent for restores or for transactions reported through `Transaction.updates`; only `purchase(package:)` sends it.
- `EntitlementInfo.isActive` is the server's calculation at the `requestedAt` moment; a value returned from the offline cache may be out of date.
- The paywall's own texts are localized from the document; the error messages the SDK shows on screen (purchase/restore error, the screen shown when the paywall cannot be drawn) and the Customer Center texts are available in 30 languages; unlisted languages fall back to English. `MonaryoError.localizedDescription` is a Turkish diagnostic text for developers; do not show it to users, write your own text based on `code` and `failureReason`.
- Images are loaded with `AsyncImage` and use the system URL cache; when offline, the surface color is shown instead of an image that has not been loaded before.
- Paywall and purchase attempt events are sent only while the paywall is open, when a purchase or restore finishes, when the SDK starts and when `offerings()` succeeds; there is no background timer.
