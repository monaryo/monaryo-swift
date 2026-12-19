import Foundation
import Testing
@testable import MonaryoSwift

@Suite("Hata kodları ve geriye uyumluluk (1.1.0)")
struct ErrorCompatibilityTests {
    @Test("Yeni sunucu kodları bilinir; bilinmeyen kod knownCode'da nil, code'da korunur")
    func serverCodes() {
        for (raw, code) in [
            ("invalid_nonce", MonaryoError.Code.invalidNonce),
            ("offer_not_found", .offerNotFound),
            ("offer_not_eligible", .offerNotEligible),
            ("test_store_disabled", .testStoreDisabled),
            ("rate_limited", .rateLimited),
            ("insufficient_balance", .insufficientBalance),
            ("idempotency_key_reused", .idempotencyKeyReused),
            ("client_spend_disabled", .clientSpendDisabled),
            ("currency_not_found", .currencyNotFound),
            ("balance_limit_exceeded", .balanceLimitExceeded),
        ] {
            let error = MonaryoError.server(.init(status: 400, code: raw))
            #expect(error.knownCode == code)
            #expect(code.rawValue == raw)
        }
        let future = MonaryoError.server(.init(status: 409, code: "brand_new_code"))
        #expect(future.knownCode == nil)
        #expect(future.code == "brand_new_code")
        #expect(MonaryoError.Code(rawValue: "brand_new_code")?.rawValue == "brand_new_code")
        #expect(MonaryoError.Code(rawValue: "") == nil)
        #expect(MonaryoError.Code.allCases.count == 24)
    }

    @Test("Kod sabitleri switch desenlerinde kullanılabilir")
    func patternMatching() {
        func describe(_ code: MonaryoError.Code?) -> String {
            switch code {
            case .invalidApiKey?: return "anahtar"
            case .offerNotEligible?: return "uygun değil"
            default: return "diğer"
            }
        }
        #expect(describe(MonaryoError.server(.init(status: 403, code: "offer_not_eligible")).knownCode) == "uygun değil")
        #expect(describe(nil) == "diğer")
    }

    @Test("Yerel hatalar client(ClientError) üzerinden taşınır; mevcut case'ler aynı kalır")
    func clientErrors() {
        let error = MonaryoError.client(.init(code: .signatureVerificationFailed, message: "imza"))
        #expect(error.code == "signature_verification_failed")
        #expect(error.errorDescription == "imza")
        #expect(error.status == nil)
        #expect(error.knownCode == nil)
        #expect(MonaryoError.ClientError.Code(rawValue: "offer_not_supported") == .offerNotSupported)
        #expect(MonaryoError.client(.init(code: .offerNotEligible, message: "")).knownCode == .offerNotEligible)
        // Mevcut köprülerin kullandığı case'ler değişmedi.
        #expect(MonaryoError.invalidConfiguration(reason: "x").code == "invalid_configuration")
        #expect(MonaryoError.purchaseCancelled.code == "purchase_cancelled")
    }

    @Test("1.0.0 önbellek kaydı (verification alanı yok) notRequested ile okunur; ham mağaza değeri korunur")
    func legacyCache() throws {
        let store = InMemoryKeyValueStore()
        let apiJSON = #"""
        { "subscriber": { "appUserId": "user_42", "requestedAt": "2026-12-12T09:30:00Z",
          "subscriptions": [ { "productId": "p", "store": "test", "status": "active", "willRenew": true, "isSandbox": true } ] } }
        """#
        let info = try MonaryoCoding.makeAPIDecoder().decode(SubscriberResponse.self, from: Data(apiJSON.utf8)).subscriber
        CustomerInfoCache(store: store).save(info, for: "user_42", at: Date())
        // 1.0.0 kaydını taklit etmek için verification alanı silinir.
        let saved = try #require(store.data(forKey: CustomerInfoCache.storageKey))
        var object = try #require(try JSONSerialization.jsonObject(with: saved) as? [String: Any])
        var customer = try #require(object["customerInfo"] as? [String: Any])
        #expect(customer["verification"] as? String == "failed" || customer["verification"] as? String == "notRequested")
        customer.removeValue(forKey: "verification")
        object["customerInfo"] = customer
        store.set(try JSONSerialization.data(withJSONObject: object), forKey: CustomerInfoCache.storageKey)
        let cache = CustomerInfoCache(store: store)
        let entry = try #require(cache.load(for: "user_42"))
        #expect(entry.customerInfo.verification == .notRequested)
        let subscription = try #require(entry.customerInfo.subscriptions.first)
        #expect(subscription.store == .test)
        #expect(subscription.storeIdentifier == "test")
        #expect(subscription.isTestStore)

        // Yeniden yazılıp okunduğunda ham değer kaybolmaz.
        cache.save(entry.customerInfo, for: "user_42", at: Date())
        #expect(cache.load(for: "user_42")?.customerInfo.subscriptions.first?.storeIdentifier == "test")
    }

    @Test("configure varsayılanları kaynak uyumlu: informational, Test Store kapalı")
    func configurationDefaults() throws {
        let env = try makeEnvironment { _ in .json(200, "{}") }
        #expect(env.monaryo.entitlementVerification == .informational)
        #expect(!env.monaryo.usesTestStore)
        #expect(Monaryo.sdkVersion == "1.4.1")
    }
}
