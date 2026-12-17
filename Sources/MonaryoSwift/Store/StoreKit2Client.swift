import Foundation
import StoreKit

/// StoreKit 2 tabanlı mağaza katmanı.
struct StoreKit2Client: StoreKitClient {
    func products(for identifiers: Set<String>) async throws -> [StoreProduct] {
        guard !identifiers.isEmpty else { return [] }
        do {
            let products = try await Product.products(for: identifiers)
            var result: [StoreProduct] = []
            for product in products {
                // Ücretsiz deneme metni yalnız uygun kullanıcıya gösterilmelidir.
                let eligible = await product.subscription?.isEligibleForIntroOffer ?? false
                result.append(StoreProduct(product: product, isEligibleForIntroOffer: eligible))
            }
            return result
        } catch {
            throw StoreFailure.monaryoError(for: error)
        }
    }

    func purchase(_ product: StoreProduct, options: StorePurchaseOptions) async throws -> StorePurchaseOutcome {
        let storeKitProduct: Product
        if let existing = product.product {
            storeKitProduct = existing
        } else {
            let fetched: [Product]
            do {
                fetched = try await Product.products(for: [product.productIdentifier])
            } catch {
                throw StoreFailure.monaryoError(for: error)
            }
            guard let first = fetched.first else {
                throw MonaryoError.productNotAvailable(productID: product.productIdentifier)
            }
            storeKitProduct = first
        }

        let purchaseOptions = try Self.makePurchaseOptions(options, product: storeKitProduct)
        let result: Product.PurchaseResult
        do {
            result = try await storeKitProduct.purchase(options: purchaseOptions)
        } catch StoreKitError.userCancelled {
            return .userCancelled
        } catch {
            throw StoreFailure.monaryoError(for: error)
        }

        switch result {
        case .success(let verification):
            return .success(Self.makeTransaction(verification))
        case .userCancelled:
            return .userCancelled
        case .pending:
            return .pending
        @unknown default:
            throw MonaryoError.store(description: "Bilinmeyen StoreKit satın alma sonucu")
        }
    }

    func latestTransactionID(for productID: String) async -> UInt64? {
        guard let verification = await Transaction.latest(for: productID) else { return nil }
        return verification.unsafePayloadValue.id
    }

    func transaction(id: String, productID: String?) async -> StoreTransaction? {
        var latest: StoreTransaction?
        if let productID, let verification = await Transaction.latest(for: productID) {
            latest = Self.makeTransaction(verification)
            if latest?.id == id { return latest }
        }
        for await verification in Transaction.all where String(verification.unsafePayloadValue.id) == id {
            return Self.makeTransaction(verification)
        }
        // StoreKit 1'in geri yüklenen işlemlerinde kimlik StoreKit 2'dekiyle aynı değildir; ürünün son işlemi bildirilir.
        return latest
    }

    /// SDK seçeneklerini StoreKit satın alma seçeneklerine çevirir.
    ///
    /// - Promosyon teklifi: imza yanıtında JWS varsa `promotionalOffer(_:compactJWS:)` (iOS 15'e geri taşınmış
    ///   StoreKit API'si), yoksa eski `promotionalOffer(offerID:keyID:nonce:signature:timestamp:)`.
    /// - Win-back: iOS 18 / macOS 15 ve üstünde ürünün `winBackOffers` listesinden kimlikle eşleşen teklif.
    static func makePurchaseOptions(_ options: StorePurchaseOptions, product: Product) throws -> Set<Product.PurchaseOption> {
        var result: Set<Product.PurchaseOption> = []
        if let token = options.appAccountToken {
            result.insert(.appAccountToken(token))
        }
        switch options.offer {
        case nil:
            break
        case .promotional(let signature):
            if let jws = signature.jws, !jws.isEmpty {
                result.formUnion(Product.PurchaseOption.promotionalOffer(signature.offerIdentifier, compactJWS: jws))
            } else {
                guard let nonce = UUID(uuidString: signature.nonce),
                      let signatureData = Data(base64Encoded: signature.signature)
                else {
                    throw MonaryoError.store(description: "Promosyon teklifi imzası çözülemedi.")
                }
                result.insert(.promotionalOffer(
                    offerID: signature.offerIdentifier,
                    keyID: signature.keyIdentifier,
                    nonce: nonce,
                    signature: signatureData,
                    timestamp: Int(signature.timestamp)
                ))
            }
        case .winBack(let offerID):
            guard #available(iOS 18.0, macOS 15.0, *) else {
                throw MonaryoError.client(.init(
                    code: .offerNotSupported,
                    message: "Win-back teklifleri iOS 18 / macOS 15 ve üstünde kullanılabilir."
                ))
            }
            guard let offer = product.subscription?.winBackOffers.first(where: { $0.id == offerID }) else {
                throw MonaryoError.client(.init(
                    code: .offerNotEligible,
                    message: "Win-back teklifi '\(offerID)' bu kullanıcı için StoreKit ürününde bulunamadı."
                ))
            }
            result.insert(.winBackOffer(offer))
        }
        return result
    }

    func currentEntitlements() async -> [StoreTransaction] {
        var transactions: [StoreTransaction] = []
        for await verification in Transaction.currentEntitlements {
            transactions.append(Self.makeTransaction(verification))
        }
        return transactions
    }

    func transactionUpdates() -> AsyncStream<StoreTransaction> {
        AsyncStream { continuation in
            let task = Task {
                for await verification in Transaction.updates {
                    continuation.yield(Self.makeTransaction(verification))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func unfinishedTransactions() async -> [StoreTransaction] {
        var transactions: [StoreTransaction] = []
        for await verification in Transaction.unfinished {
            transactions.append(Self.makeTransaction(verification))
        }
        return transactions
    }

    func purchaseIntents() -> AsyncStream<StorePurchaseIntent> {
        AsyncStream { continuation in
            guard #available(iOS 16.4, macOS 14.4, *) else {
                continuation.finish()
                return
            }
            let task = Task {
                for await intent in PurchaseIntent.intents {
                    continuation.yield(Self.makePurchaseIntent(intent))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    @available(iOS 16.4, macOS 14.4, *)
    private static func makePurchaseIntent(_ intent: PurchaseIntent) -> StorePurchaseIntent {
        var winBackOfferID: String?
        // App Store'un seçtirdiği win-back teklifi yalnız StoreKit ürününde hâlâ sunuluyorsa uygulanır; aksi halde
        // satın alma teklifsiz sürer.
        if #available(iOS 18.0, macOS 15.0, *), let offer = intent.offer, offer.type == .winBack,
           intent.product.subscription?.winBackOffers.contains(where: { $0.id == offer.id }) == true {
            winBackOfferID = offer.id
        }
        return StorePurchaseIntent(
            storeProduct: StoreProduct(product: intent.product),
            winBackOfferIdentifier: winBackOfferID
        )
    }

    func syncWithAppStore() async throws {
        do {
            try await AppStore.sync()
        } catch {
            throw StoreFailure.monaryoError(for: error)
        }
    }

    /// Yerel doğrulama sonucundan bağımsız olarak JWS sunucuya gönderilir; asıl doğrulamayı
    /// Monaryo Apple kök sertifika zincirine göre yapar.
    static func makeTransaction(_ verification: StoreKit.VerificationResult<Transaction>) -> StoreTransaction {
        let transaction = verification.unsafePayloadValue
        var details: StoreTransactionDetails?
        if case .verified(let verified) = verification {
            details = StoreTransactionDetails(
                environment: environment(of: verified),
                isConsumable: verified.productType == .consumable,
                purchasedAt: verified.purchaseDate,
                expiresAt: verified.expirationDate,
                revokedAt: verified.revocationDate,
                isUpgraded: verified.isUpgraded,
                appAccountToken: verified.appAccountToken
            )
        }
        return StoreTransaction(
            id: String(transaction.id),
            productID: transaction.productID,
            jwsRepresentation: verification.jwsRepresentation,
            verifiedDetails: details,
            finish: { await transaction.finish() }
        )
    }

    private static func environment(of transaction: Transaction) -> StoreTransactionDetails.Environment {
        let name: String
        if #available(iOS 16.0, macOS 13.0, *) {
            name = transaction.environment.rawValue
        } else {
            name = transaction.environmentStringRepresentation
        }
        return StoreTransactionDetails.Environment(rawValue: name.lowercased()) ?? .unknown
    }
}
