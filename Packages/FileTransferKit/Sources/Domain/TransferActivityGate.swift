import Foundation

public nonisolated enum TransferActivityDirection: Sendable {
    case send, receive
}

public nonisolated enum TransferActivityOutcome: Sendable {
    case success, failure
}

/// System-surface progress display for a transfer batch (Live Activity on
/// iOS). All methods are fire-and-forget: display is best-effort and must
/// never affect transfer behavior. Keyed by the batch transferID.
@MainActor
public protocol TransferActivityGate: AnyObject {
    func startActivity(key: String, peerName: String, direction: TransferActivityDirection, totalItems: Int)
    func updateActivity(key: String, progress: Double, completedItems: Int)
    func endActivity(key: String, outcome: TransferActivityOutcome)
    /// Takes everything down while the system shows the progress itself.
    func setHidden(_ isHidden: Bool)
}

extension TransferActivityGate {
    public func setHidden(_ isHidden: Bool) {}
}
