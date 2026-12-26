import Foundation
import StoreKit

/// `AdRemovalGate` over StoreKit 2: a single non-consumable product.
/// Stateless — StoreKit itself is the source of truth for entitlements.
public nonisolated final class StoreKitAdRemovalService: AdRemovalGate {
    public init() {}

    static let productID = "com.qstrnd.FileTransfer.removeAds"

    public func isAdFree() async -> Bool {
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result,
               transaction.productID == Self.productID,
               transaction.revocationDate == nil {
                return true
            }
        }
        return false
    }

    public func displayPrice() async -> String? {
        try? await product()?.displayPrice
    }

    public func purchase() async throws(AdRemovalError) -> Bool {
        guard let product = try? await product() else { throw .productUnavailable }
        let result: Product.PurchaseResult
        do {
            result = try await product.purchase()
        } catch {
            throw .purchaseFailed
        }
        switch result {
        case .success(let verification):
            guard case .verified(let transaction) = verification else { throw .verificationFailed }
            await transaction.finish()
            return true
        case .userCancelled, .pending:
            return false
        @unknown default:
            return false
        }
    }

    public func restore() async -> Bool {
        try? await AppStore.sync()
        return await isAdFree()
    }

    public func entitlementUpdates() -> AsyncStream<Bool> {
        AsyncStream { continuation in
            let task = Task {
                for await update in Transaction.updates {
                    guard case .verified(let transaction) = update,
                          transaction.productID == Self.productID else { continue }
                    await transaction.finish()
                    continuation.yield(await self.isAdFree())
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func product() async throws -> Product? {
        try await Product.products(for: [Self.productID]).first
    }
}
