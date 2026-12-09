import Foundation
import StoreKit

/// The one-time purchase as the paywall shows it.
struct ProProduct: Equatable, Sendable {
    let displayName: String
    /// The price in the buyer's currency, formatted by the App Store ("$9.99", "₹999").
    let displayPrice: String
}

enum PurchaseOutcome: Equatable, Sendable {
    case purchased
    /// The purchase waits for an approval (Ask to Buy) or a bank step.
    case pending
    case cancelled
}

enum PurchaseError: Error, Equatable {
    /// The App Store did not return the product (not set up yet, or no connection).
    case productUnavailable
    /// The App Store could not verify the transaction.
    case unverified
}

/// The store behind OpenStrain Pro. The app talks to this protocol, so the StoreKit
/// implementation can be replaced in tests.
protocol PurchaseStore: Sendable {
    func product() async throws -> ProProduct
    func purchase() async throws -> PurchaseOutcome
    /// Asks the App Store again for earlier purchases ("Restore Purchases").
    func restore() async throws
    /// True when this Apple ID owns Pro.
    func isEntitled() async -> Bool
    /// Fires whenever a transaction arrives outside a purchase started here (approval, another device, refund).
    func entitlementChanges() -> AsyncStream<Void>
}

/// StoreKit 2: one non-consumable product. Receipts are verified by StoreKit on the device;
/// nothing is sent to a server of ours.
struct StoreKitPurchaseStore: PurchaseStore {
    static let productID = "pro_lifetime"

    func product() async throws -> ProProduct {
        let product = try await storeProduct()
        return ProProduct(displayName: product.displayName, displayPrice: product.displayPrice)
    }

    func purchase() async throws -> PurchaseOutcome {
        switch try await storeProduct().purchase() {
        case .success(let verification):
            guard case .verified(let transaction) = verification else { throw PurchaseError.unverified }
            await transaction.finish()
            return .purchased
        case .pending:
            return .pending
        case .userCancelled:
            return .cancelled
        @unknown default:
            return .cancelled
        }
    }

    func restore() async throws {
        try await AppStore.sync()
    }

    func isEntitled() async -> Bool {
        for await entitlement in Transaction.currentEntitlements {
            if case .verified(let transaction) = entitlement, transaction.productID == Self.productID, transaction.revocationDate == nil {
                return true
            }
        }
        return false
    }

    func entitlementChanges() -> AsyncStream<Void> {
        AsyncStream { continuation in
            let listener = Task {
                for await update in Transaction.updates {
                    if case .verified(let transaction) = update {
                        await transaction.finish()
                    }
                    continuation.yield()
                }
            }
            continuation.onTermination = { _ in listener.cancel() }
        }
    }

    private func storeProduct() async throws -> Product {
        guard let product = try await Product.products(for: [Self.productID]).first else { throw PurchaseError.productUnavailable }
        return product
    }
}

#if DEBUG
/// An in-memory store for UI tests and previews (`-openstrain-fake-store`): nothing is owned at
/// launch and a purchase succeeds at once. Compiled into debug builds only.
final class FakePurchaseStore: PurchaseStore, @unchecked Sendable {
    private let lock = NSLock()
    private var owned: Bool
    var outcome: PurchaseOutcome
    var productError: PurchaseError?

    init(owned: Bool = false, outcome: PurchaseOutcome = .purchased) {
        self.owned = owned
        self.outcome = outcome
    }

    func product() async throws -> ProProduct {
        if let productError { throw productError }
        return ProProduct(displayName: "OpenStrain Pro", displayPrice: "$9.99")
    }

    func purchase() async throws -> PurchaseOutcome {
        if outcome == .purchased { lock.withLock { owned = true } }
        return outcome
    }

    func restore() async throws {}

    func isEntitled() async -> Bool {
        lock.withLock { owned }
    }

    func entitlementChanges() -> AsyncStream<Void> {
        AsyncStream { $0.finish() }
    }

    /// What "Restore Purchases" finds, or a refund taking Pro away.
    func setOwned(_ value: Bool) {
        lock.withLock { owned = value }
    }
}
#endif
