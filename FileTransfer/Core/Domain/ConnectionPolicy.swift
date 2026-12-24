import Foundation

/// Pure, stateless business rules for peer connections.
/// All methods are static — no storage, no side effects, trivially testable.
enum ConnectionPolicy {

    /// Seconds a connection request waits for an answer.
    nonisolated static let requestTimeout: TimeInterval = 30

    // MARK: - Initiation rules

    /// Returns `true` when the local user is allowed to initiate a connection to
    /// a peer currently in `state`. This is the single source of truth for
    /// whether the "tap to connect" gesture should be honoured.
    static func canInitiate(from state: PeerConnectionState) -> Bool {
        // A valid transition exists exactly when canInitiate should be true.
        state.applying(.initiateConnection) != nil
    }

    // MARK: - Known devices

    /// Returns `true` when the two devices have connected before, so the
    /// request needs no confirmation.
    ///
    /// The ID isn't cryptographic proof: a modified app could announce another
    /// device's ID (see "Multipeer identity" in TODO.md). Turning Auto-connect
    /// off makes this device ask every time.
    static func isKnown(_ peer: Peer, history: some ConnectionHistoryStore) -> Bool {
        if let id = peer.deviceID { return history.hasConnected(to: id) }
        // The ID is missing when the invitation arrives before the browser has
        // reported its sender; the name has to do then.
        return history.allRecords().contains { $0.displayName == peer.displayName }
    }
}
