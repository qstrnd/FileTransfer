import Domain
import Foundation

/// What "Send to <last device>" has to do next.
nonisolated enum QuickResendStep: Equatable, Sendable {
    /// Nothing has been sent yet, so there is no last device.
    case noRecipient
    /// The last device isn't among the nearby devices. Carries its stored name.
    case notNearby(displayName: String)
    /// Already connected: go straight to choosing what to send.
    case ready(Peer)
    /// Nearby but not connected: ask it to connect first.
    case connect(Peer)
    /// A connection to it is already being set up: wait for it.
    case waitForConnection(Peer)
}

/// Pure rules for "Send to <last device>". Like `ConnectionPolicy`, it stays on
/// the main actor because `Peer`'s Hashable conformance is main-actor isolated.
nonisolated enum QuickResendPolicy {
    /// The nearby peer that is the device in `record`, matched by device ID
    /// so a device that changed its name is still found.
    static func nearbyPeer(for record: ConnectionRecord?, among discovered: [Peer]) -> Peer? {
        guard let record else { return nil }
        return discovered.first { $0.deviceID == record.deviceID }
    }

    static func step(
        for record: ConnectionRecord?,
        discovered: [Peer],
        states: [Peer: PeerConnectionState]
    ) -> QuickResendStep {
        guard let record else { return .noRecipient }
        guard let peer = nearbyPeer(for: record, among: discovered) else {
            return .notNearby(displayName: record.displayName)
        }
        switch states[peer] ?? .idle {
        case .connected:        return .ready(peer)
        case .connecting:       return .waitForConnection(peer)
        case .idle, .rejected:  return .connect(peer)
        }
    }
}
