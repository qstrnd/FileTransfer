import Domain
import Foundation
import Observation

/// "Send to <last device>": remembers which device something was last sent
/// to, and takes the user from one tap to choosing what to send to it,
/// connecting first when needed.
///
/// The connection itself is started by the caller (the screen's view model
/// owns the connection state machine). This use case decides the step, keeps
/// track of the device it is waiting for, and says when it is ready.
@Observable
final class QuickResendUseCase {
    /// The device something was most recently sent to, as last stored.
    private(set) var lastRecipient: ConnectionRecord?
    /// The device a quick resend is waiting to connect to.
    private(set) var awaitingPeer: Peer?

    private let history: any ConnectionHistoryStore

    init(history: any ConnectionHistoryStore) {
        self.history = history
        self.lastRecipient = history.lastSendRecord()
    }

    /// Remembers `peers` as the latest recipients.
    func recordSend(to peers: [Peer], at date: Date = .now) {
        guard !peers.isEmpty else { return }
        history.recordSend(to: peers, at: date)
        lastRecipient = history.lastSendRecord()
    }

    /// Starts a quick resend. A `.connect` or `.waitForConnection` step makes
    /// this wait for that device; `connectionSucceeded` then reports it ready.
    func begin(discovered: [Peer], states: [Peer: PeerConnectionState]) -> QuickResendStep {
        let step = QuickResendPolicy.step(for: lastRecipient, discovered: discovered, states: states)
        switch step {
        case .connect(let peer), .waitForConnection(let peer):
            awaitingPeer = peer
        case .ready, .noRecipient, .notNearby:
            awaitingPeer = nil
        }
        return step
    }

    /// A connection to `peer` was set up. True when it's the one a quick
    /// resend was waiting for: the caller goes on to choosing what to send.
    func connectionSucceeded(_ peer: Peer) -> Bool {
        guard awaitingPeer == peer else { return false }
        awaitingPeer = nil
        return true
    }

    /// The connection to `peer` failed or was declined: stop waiting for it.
    func connectionFailed(_ peer: Peer) {
        if awaitingPeer == peer { awaitingPeer = nil }
    }
}
