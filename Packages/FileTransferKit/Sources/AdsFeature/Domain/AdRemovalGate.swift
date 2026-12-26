import Foundation

/// The one-time "Remove Ads" purchase. Implemented over StoreKit in
/// Infrastructure; the banner's view model only ever sees this.
public protocol AdRemovalGate: Sendable {
    /// Whether the user owns the ad-free entitlement right now.
    func isAdFree() async -> Bool
    /// Localised price of the purchase, or nil while the store is unreachable.
    func displayPrice() async -> String?
    /// Starts the purchase. Returns true once the entitlement is granted,
    /// false if the user cancelled or it awaits approval (Ask to Buy).
    func purchase() async throws(AdRemovalError) -> Bool
    /// Re-syncs past purchases with the store and reports the result.
    func restore() async -> Bool
    /// Emits the entitlement whenever it changes outside a purchase call
    /// (Ask to Buy approved, refund, purchase on another device).
    func entitlementUpdates() -> AsyncStream<Bool>
}

public nonisolated enum AdRemovalError: Error, Equatable {
    case productUnavailable
    case purchaseFailed
    case verificationFailed
}
