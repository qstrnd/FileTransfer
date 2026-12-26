import Domain
import Foundation

/// What the screen shows for one attempt at sending a batch of photos
/// or files to one or more devices.
nonisolated struct OutgoingBatchTransfer: Identifiable {
    let id = UUID()
    /// Items sent to each device (a Live Photo counts as two).
    let totalItems: Int
    let peerCount: Int
    private(set) var completions: Int = 0
    private(set) var failures: Int = 0
    var progress: Double = 0
    /// Of all items for all devices; 0 while unknown.
    var totalBytes: Double = 0
    /// Nothing moves until a device is back.
    var isPaused = false
    /// A device had no room for an item.
    private(set) var lacksSpace = false

    var totalCompletions: Int { totalItems * peerCount }
    /// Failures are terminal outcomes too — a batch with failed items still ends.
    var isComplete: Bool { totalItems == 0 || completions + failures >= totalCompletions }
    var hasFailed: Bool { failures > 0 }

    mutating func recordCompletion() {
        completions = min(completions + 1, totalCompletions)
    }

    mutating func recordFailure(_ error: TransferSendError) {
        if error == .serverRejected(status: 413) { lacksSpace = true }
        failures = min(failures + 1, totalCompletions)
    }
}
