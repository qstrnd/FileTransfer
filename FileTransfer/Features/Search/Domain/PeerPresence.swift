import Foundation

/// Remembers when each discovered peer was last reported nearby, so peers that
/// went away without a "lost" event can be dropped.
///
/// Multipeer discovery doesn't always report a peer leaving (an app that is
/// force-quit or suspended can linger for minutes). A fresh scan reports every
/// peer that is still advertising, so a peer not reported since a scan started
/// is gone.
nonisolated struct PeerPresence {
    private var lastSeen: [Peer.ID: Date] = [:]

    init() {}

    mutating func markSeen(_ peer: Peer, at date: Date) {
        lastSeen[peer.id] = date
    }

    mutating func forget(_ peer: Peer) {
        lastSeen.removeValue(forKey: peer.id)
    }

    mutating func reset() {
        lastSeen = [:]
    }

    /// The `peers` not reported since `scanStart`.
    func peersNotSeen(since scanStart: Date, among peers: [Peer]) -> [Peer] {
        peers.filter { (lastSeen[$0.id] ?? .distantPast) < scanStart }
    }

    /// Entries in `peers` that are `peer` under an older name: same device,
    /// different display name (the user renamed it or picked a new emoji).
    static func earlierNames(of peer: Peer, in peers: [Peer]) -> [Peer] {
        guard let deviceID = peer.deviceID else { return [] }
        return peers.filter { $0.deviceID == deviceID && $0 != peer }
    }

    /// `peers` with the connected ones first, otherwise in the same order.
    static func connectedFirst(_ peers: [Peer], isConnected: (Peer) -> Bool) -> [Peer] {
        peers.filter(isConnected) + peers.filter { !isConnected($0) }
    }
}
