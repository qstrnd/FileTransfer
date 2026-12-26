import Foundation

/// Pure, stateless business rules for peer connections.
/// All methods are static — no storage, no side effects, trivially testable.
public nonisolated enum ConnectionPolicy {

    /// Seconds a connection request waits for an answer.
    public nonisolated static let requestTimeout: TimeInterval = 30

    // MARK: - Initiation rules

    /// Returns `true` when the local user is allowed to initiate a connection to
    /// a peer currently in `state`. This is the single source of truth for
    /// whether the "tap to connect" gesture should be honoured.
    public static func canInitiate(from state: PeerConnectionState) -> Bool {
        // A valid transition exists exactly when canInitiate should be true.
        state.applying(.initiateConnection) != nil
    }

    // MARK: - Connecting without asking

    /// Whether a request from `peer` is let in without a prompt.
    @MainActor public static func letsIn(_ peer: Peer, choice: AutoConnect, history: some ConnectionHistoryStore) -> Bool {
        switch choice {
        case .known: isKnown(peer, history: history)
        case .trusted: isKnown(peer, history: history) && history.isTrusted(peer.deviceID)
        case .off: false
        }
    }

    /// Whether this device connects to `peer`, only discovered so far, by itself.
    @MainActor public static func connectsByItself(to peer: Peer, choice: AutoConnect, history: some ConnectionHistoryStore) -> Bool {
        switch choice {
        case .known: canReconnect(to: peer, history: history)
        case .trusted: canReconnect(to: peer, history: history) && history.isTrusted(peer.deviceID)
        case .off: false
        }
    }

    // MARK: - Known devices

    /// Whether `peer` is a device accepted before, so its request needs no
    /// confirmation. Its ID isn't enough, since any app can announce it: the
    /// key it proved on this connection has to be the one it had then.
    @MainActor public static func isKnown(_ peer: Peer, history: some ConnectionHistoryStore) -> Bool {
        guard let id = peer.deviceID, let key = peer.keyFingerprint else { return false }
        return history.keyFingerprint(for: id) == key
    }

    /// Whether `peer`, only discovered so far, looks like a known device. The
    /// connection then insists on the key it had before.
    @MainActor public static func canReconnect(to peer: Peer, history: some ConnectionHistoryStore) -> Bool {
        history.keyFingerprint(for: peer.deviceID) != nil
    }
}
