import Foundation

@MainActor
protocol NearbySessionServiceDelegate: AnyObject {
    func didDiscover(peer: Peer)
    func didLose(peer: Peer)
    func didConnect(peer: Peer)
    func didDisconnect(peer: Peer)
    func didReceiveInvitation(from peer: Peer)
    /// Called instead of `didReceiveInvitation` when the sender flagged the invite as a reconnect.
    /// Implementations should auto-accept if the peer is in connection history.
    func didReceiveReconnectInvitation(from peer: Peer)
    /// The sender withdrew an invitation that was still waiting for an answer.
    func didCancelInvitation(from peer: Peer)
    /// The device answering a request proved another key than `peer` had before.
    /// The connection is refused; `didDisconnect` follows.
    func didFindDifferentKey(for peer: Peer)
    func didReceive(message: TransferMessage)
    func didStartReceivingMedia(transferID: String, totalCount: Int, from peer: Peer)
    func didReceiveMediaItem(
        transferID: String, index: Int, totalCount: Int,
        at url: URL, kind: MediaFileKind, fileName: String?,
        from peer: Peer
    )
    func didReceiveContact(data: Data, from peer: Peer)
    func didReceivePing(from peer: Peer)
    func didReceivePong(from peer: Peer)
    func didStartReceivingFile(transferID: String, totalCount: Int, from peer: Peer)
    func didReceiveFile(
        transferID: String, index: Int, totalCount: Int,
        at url: URL, name: String,
        from peer: Peer
    )
    /// The sender gave up on an incoming batch (cancelled, or items failed for
    /// good). Items of it that already arrived, or arrive later, are discarded.
    func didAbandonTransfer(transferID: String, from peer: Peer)
    /// `peer` says how much of an item this device is sending has arrived.
    func didReportReceived(_ bytes: Int64, ofItem itemKey: String, from peer: Peer)
}

extension NearbySessionServiceDelegate {
    func didReceiveReconnectInvitation(from peer: Peer) {}
    func didCancelInvitation(from peer: Peer) {}
    func didFindDifferentKey(for peer: Peer) {}
    func didStartReceivingMedia(transferID: String, totalCount: Int, from peer: Peer) {}
    func didReceiveMediaItem(
        transferID: String, index: Int, totalCount: Int,
        at url: URL, kind: MediaFileKind, fileName: String?,
        from peer: Peer
    ) {}
    func didReceiveContact(data: Data, from peer: Peer) {}
    func didReceivePing(from peer: Peer) {}
    func didReceivePong(from peer: Peer) {}
    func didStartReceivingFile(transferID: String, totalCount: Int, from peer: Peer) {}
    func didReceiveFile(
        transferID: String, index: Int, totalCount: Int,
        at url: URL, name: String,
        from peer: Peer
    ) {}
    func didAbandonTransfer(transferID: String, from peer: Peer) {}
    func didReportReceived(_ bytes: Int64, ofItem itemKey: String, from peer: Peer) {}
}

@MainActor
protocol NearbySessionService: AnyObject {
    var delegate: (any NearbySessionServiceDelegate)? { get set }
    /// True while bytes of an incoming item are arriving on any transport.
    var isReceiving: Bool { get }
    func start(displayName: String, deviceID: UUID)
    func stop()
    func connect(to peer: Peer, isReconnect: Bool)
    /// Withdraws an invitation `peer` hasn't answered yet and tells it so.
    func cancelConnection(to peer: Peer)
    func disconnect(from peer: Peer)
    func send(text: String, to peer: Peer)
    /// `onItemCompleted` fires once per file with the item's terminal outcome —
    /// `.success` when delivered, `.failure` after every transport and retry
    /// has been exhausted. Failures must be reported, never swallowed.
    @discardableResult
    func sendMedia(_ files: [MediaFileToSend], to peer: Peer, onItemCompleted: @escaping @MainActor (Result<Void, TransferSendError>) -> Void) -> [Progress]
    @discardableResult
    func sendFiles(_ files: [FileToSend], to peer: Peer, onItemCompleted: @escaping @MainActor (Result<Void, TransferSendError>) -> Void) -> [Progress]
    func sendContact(data: Data, to peer: Peer)
    func sendPing(to peer: Peer)
    func sendPong(to peer: Peer)
    func acceptInvitation(from peer: Peer)
    func declineInvitation(from peer: Peer)
    /// Scans for nearby peers again, so `didDiscover` reports every peer that
    /// is still advertising. Existing connections are unaffected.
    func refreshDiscovery()
}

extension NearbySessionService {
    var isReceiving: Bool { false }
    func cancelConnection(to peer: Peer) {}
    func disconnect(from peer: Peer) {}
    func refreshDiscovery() {}
    func sendMedia(_ files: [MediaFileToSend], to peer: Peer, onItemCompleted: @escaping @MainActor (Result<Void, TransferSendError>) -> Void) -> [Progress] { [] }
    func sendFiles(_ files: [FileToSend], to peer: Peer, onItemCompleted: @escaping @MainActor (Result<Void, TransferSendError>) -> Void) -> [Progress] { [] }
    func sendContact(data: Data, to peer: Peer) {}
    func sendPing(to peer: Peer) {}
    func sendPong(to peer: Peer) {}
}
