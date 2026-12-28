import Domain
import Foundation

// MARK: - PeerSessionEvents

/// Events the ViewModel must handle in response to peer activity.
/// Named from the ViewModel's perspective, not the service's.
@MainActor
protocol PeerSessionEvents: AnyObject {
    func peerDiscovered(_ peer: Peer)
    func peerLost(_ peer: Peer)
    func peerConnected(_ peer: Peer)
    func peerDisconnected(_ peer: Peer)
    /// `peer` disconnected on purpose; `peerDisconnected` follows.
    func peerSaidGoodbye(_ peer: Peer)
    /// One of the two needs an update before they can connect.
    func peerIncompatible(_ peer: Peer, _ compatibility: PeerCompatibility)
    func invitationReceived(from peer: Peer)
    /// Called when a reconnect-flagged invitation arrives; should auto-accept if peer is in history.
    func reconnectInvitationReceived(from peer: Peer)
    /// The sender withdrew an invitation that was still waiting for an answer.
    func invitationCancelled(by peer: Peer)
    /// The device answering a request isn't the one known by that ID.
    func peerIdentified(_ peer: Peer, as known: Peer)
    func keysCompared(with peer: Peer, code: String)
    func comparisonAnswered(_ matches: Bool, by peer: Peer)
    func messageReceived(_ message: TransferMessage)
    func mediaTransferStarted(transferID: String, totalCount: Int, from peer: Peer)
    func mediaItemReceived(
        transferID: String, index: Int, totalCount: Int,
        at url: URL, kind: MediaFileKind, fileName: String?,
        from peer: Peer
    )
    func contactReceived(data: Data, from peer: Peer)
    func peerPinged(_ peer: Peer)
    func peerPonged(_ peer: Peer)
    func fileTransferStarted(transferID: String, totalCount: Int, from peer: Peer)
    func fileItemReceived(
        transferID: String, index: Int, totalCount: Int,
        at url: URL, name: String,
        from peer: Peer
    )
    /// The sender gave up on an incoming batch; drop what arrived of it.
    func transferAbandoned(transferID: String, from peer: Peer)
    /// How much of an item has arrived.
    func itemProgressed(transferID: String, itemKey: String, fraction: Double)
    /// `peer` is back, and it didn't get everything before the app was closed.
    func unfinishedSendsFound(to peer: Peer)
}

// MARK: - PeerSessionAdapter

/// Translates NearbySessionService delegate callbacks into PeerSessionEvents,
/// decoupling SearchViewModel from the service-layer protocol.
final class PeerSessionAdapter: NearbySessionServiceDelegate {
    weak var events: (any PeerSessionEvents)?

    func didDiscover(peer: Peer)                   { events?.peerDiscovered(peer) }
    func didLose(peer: Peer)                        { events?.peerLost(peer) }
    func didConnect(peer: Peer)                     { events?.peerConnected(peer) }
    func didDisconnect(peer: Peer)                  { events?.peerDisconnected(peer) }
    func didSayGoodbye(peer: Peer)                  { events?.peerSaidGoodbye(peer) }
    func didFindIncompatible(peer: Peer, _ compatibility: PeerCompatibility) { events?.peerIncompatible(peer, compatibility) }
    func didReceiveInvitation(from peer: Peer)      { events?.invitationReceived(from: peer) }
    func didReceiveReconnectInvitation(from peer: Peer) { events?.reconnectInvitationReceived(from: peer) }
    func didCancelInvitation(from peer: Peer)       { events?.invitationCancelled(by: peer) }
    func didIdentify(_ peer: Peer, as known: Peer)  { events?.peerIdentified(peer, as: known) }
    func didCompareKeys(with peer: Peer, code: String) { events?.keysCompared(with: peer, code: code) }
    func didAnswerComparison(_ matches: Bool, from peer: Peer) { events?.comparisonAnswered(matches, by: peer) }
    func didReceive(message: TransferMessage)       { events?.messageReceived(message) }
    func didReceivePing(from peer: Peer)            { events?.peerPinged(peer) }
    func didReceivePong(from peer: Peer)            { events?.peerPonged(peer) }
    func didAbandonTransfer(transferID: String, from peer: Peer) {
        events?.transferAbandoned(transferID: transferID, from: peer)
    }

    func didReceiveBytes(_ bytes: Int64, of size: Int64, ofItem itemKey: String, from peer: Peer) {
        guard size > 0 else { return }
        events?.itemProgressed(
            transferID: String(itemKey.prefix { $0 != "/" }), itemKey: itemKey, fraction: Double(bytes) / Double(size))
    }

    func didFindUnfinishedSends(to peer: Peer) { events?.unfinishedSendsFound(to: peer) }

    func didStartReceivingMedia(transferID: String, totalCount: Int, from peer: Peer) {
        events?.mediaTransferStarted(transferID: transferID, totalCount: totalCount, from: peer)
    }

    func didReceiveMediaItem(
        transferID: String, index: Int, totalCount: Int,
        at url: URL, kind: MediaFileKind, fileName: String?,
        from peer: Peer
    ) {
        events?.mediaItemReceived(
            transferID: transferID, index: index, totalCount: totalCount,
            at: url, kind: kind, fileName: fileName, from: peer
        )
    }

    func didReceiveContact(data: Data, from peer: Peer) {
        events?.contactReceived(data: data, from: peer)
    }

    func didStartReceivingFile(transferID: String, totalCount: Int, from peer: Peer) {
        events?.fileTransferStarted(transferID: transferID, totalCount: totalCount, from: peer)
    }

    func didReceiveFile(
        transferID: String, index: Int, totalCount: Int,
        at url: URL, name: String,
        from peer: Peer
    ) {
        events?.fileItemReceived(
            transferID: transferID, index: index, totalCount: totalCount,
            at: url, name: name, from: peer
        )
    }
}
