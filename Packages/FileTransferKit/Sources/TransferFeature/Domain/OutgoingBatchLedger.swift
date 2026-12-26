import Domain
import Foundation

/// Per-device bookkeeping for one outgoing batch across its attempts: the
/// first send and any retries.
///
/// Receivers only accept a batch whole, so the ledger tracks devices, not
/// items: a device either got every item in some attempt (`delivered`) or had
/// a failure in its latest attempt (`failedPeers`) and is a retry candidate.
/// Outcomes are tagged with the attempt they belong to, so a late callback
/// from a cancelled or superseded attempt can't count against a newer one.
nonisolated struct OutgoingBatchLedger {
    let itemsPerPeer: Int
    private(set) var attempt = 0
    /// Devices that received every item in some attempt.
    private(set) var delivered: Set<Peer.ID> = []
    /// Devices with at least one failed item in their latest attempt.
    private(set) var failedPeers: Set<Peer.ID> = []
    private var successes: [Peer.ID: Int] = [:]
    private var outcomes: [Peer.ID: Int] = [:]

    init(itemsPerPeer: Int) {
        self.itemsPerPeer = itemsPerPeer
    }

    /// Starts a new attempt for `peers` and returns its number. Earlier
    /// outcomes for these devices are forgotten; other devices keep theirs.
    mutating func begin(_ peers: [Peer.ID]) -> Int {
        attempt += 1
        for id in peers {
            successes[id] = 0
            outcomes[id] = 0
            failedPeers.remove(id)
        }
        return attempt
    }

    /// Ends the current attempt without starting another, so its remaining
    /// outcomes (e.g. from cancelled items) are ignored.
    mutating func endAttempt() {
        attempt += 1
    }

    /// Records one item's outcome for `peer`. Returns false, and changes
    /// nothing, when the outcome belongs to an earlier attempt or the device
    /// already has an outcome for every item.
    @discardableResult
    mutating func record(success: Bool, for peer: Peer.ID, attempt: Int) -> Bool {
        guard attempt == self.attempt, let count = outcomes[peer], count < itemsPerPeer else {
            return false
        }
        outcomes[peer] = count + 1
        if success {
            let done = (successes[peer] ?? 0) + 1
            successes[peer] = done
            if done == itemsPerPeer { delivered.insert(peer) }
        } else {
            failedPeers.insert(peer)
        }
        return true
    }

    /// Devices of the latest attempt that can be retried: those that failed
    /// and haven't received the batch in some other attempt.
    var retryablePeers: Set<Peer.ID> { failedPeers.subtracting(delivered) }
}
