import Foundation

@MainActor
public protocol NearbySessionServiceDelegate: AnyObject {
    func didDiscover(peer: Peer)
    func didLose(peer: Peer)
    func didConnect(peer: Peer)
    func didDisconnect(peer: Peer)
    /// The other side ended the connection on purpose, rather than going out of
    /// reach. `didDisconnect` follows.
    func didSayGoodbye(peer: Peer)
    /// The app on one of the two is too old for the other. Nobody was asked,
    /// and nothing was sent. When this device asked, `didDisconnect` follows.
    func didFindIncompatible(peer: Peer, _ compatibility: PeerCompatibility)
    func didReceiveInvitation(from peer: Peer)
    /// Called instead of `didReceiveInvitation` when the sender flagged the invite as a reconnect.
    /// Implementations should auto-accept if the peer is in connection history.
    func didReceiveReconnectInvitation(from peer: Peer)
    /// The sender withdrew an invitation that was still waiting for an answer.
    func didCancelInvitation(from peer: Peer)
    /// `peer` was a stranger, listed under a temporary ID. It proved who it is
    /// now, and everything from here on is about `known`.
    func didIdentify(_ peer: Peer, as known: Peer)
    /// Both devices worked out the code to compare, whichever of them asked.
    /// `peer` has the key the code covers.
    func didCompareKeys(with peer: Peer, code: String)
    /// Whether the person at `peer` says the codes are the same.
    func didAnswerComparison(_ matches: Bool, from peer: Peer)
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
    /// `peer` is connected and accepts uploads now.
    func didBecomeReadyForUploads(peer: Peer)
    /// How much of an item has arrived, for the progress shown.
    func didReceiveBytes(_ bytes: Int64, of size: Int64, ofItem itemKey: String, from peer: Peer)
    /// `peer` is back, and sends to it from before the app was closed can go
    /// on: see `resumeSends`.
    func didFindUnfinishedSends(to peer: Peer)
}

extension NearbySessionServiceDelegate {
    public func didSayGoodbye(peer: Peer) {}
    public func didFindIncompatible(peer: Peer, _ compatibility: PeerCompatibility) {}
    public func didReceiveReconnectInvitation(from peer: Peer) {}
    public func didCancelInvitation(from peer: Peer) {}
    public func didIdentify(_ peer: Peer, as known: Peer) {}
    public func didCompareKeys(with peer: Peer, code: String) {}
    public func didAnswerComparison(_ matches: Bool, from peer: Peer) {}
    public func didStartReceivingMedia(transferID: String, totalCount: Int, from peer: Peer) {}
    public func didReceiveMediaItem(
        transferID: String, index: Int, totalCount: Int,
        at url: URL, kind: MediaFileKind, fileName: String?,
        from peer: Peer
    ) {}
    public func didReceiveContact(data: Data, from peer: Peer) {}
    public func didReceivePing(from peer: Peer) {}
    public func didReceivePong(from peer: Peer) {}
    public func didStartReceivingFile(transferID: String, totalCount: Int, from peer: Peer) {}
    public func didReceiveFile(
        transferID: String, index: Int, totalCount: Int,
        at url: URL, name: String,
        from peer: Peer
    ) {}
    public func didAbandonTransfer(transferID: String, from peer: Peer) {}
    public func didReportReceived(_ bytes: Int64, ofItem itemKey: String, from peer: Peer) {}
    public func didBecomeReadyForUploads(peer: Peer) {}
    public func didReceiveBytes(_ bytes: Int64, of size: Int64, ofItem itemKey: String, from peer: Peer) {}
    public func didFindUnfinishedSends(to peer: Peer) {}
}

@MainActor
public protocol NearbySessionService: AnyObject {
    var delegate: (any NearbySessionServiceDelegate)? { get set }
    /// True while bytes of an incoming item are arriving on any transport.
    var isReceiving: Bool { get }
    /// Called again while running, it only announces the new name.
    func start(displayName: String)
    func stop()
    func connect(to peer: Peer, isReconnect: Bool)
    /// Withdraws an invitation `peer` hasn't answered yet and tells it so.
    func cancelConnection(to peer: Peer)
    func disconnect(from peer: Peer)
    /// Takes back everything a device that may be away was allowed to do. Has
    /// no default, so that a service that wraps another can't leave it out.
    func forget(_ peer: Peer)
    func send(text: String, to peer: Peer)
    /// `onItemCompleted` fires once per file with the item's terminal outcome —
    /// `.success` when delivered, `.failure` after every transport and retry
    /// has been exhausted. Failures must be reported, never swallowed.
    @discardableResult
    func sendMedia(_ files: [MediaFileToSend], to peer: Peer, onItemCompleted: @escaping @MainActor (Result<Void, TransferSendError>) -> Void) -> [Progress]
    @discardableResult
    func sendFiles(_ files: [FileToSend], to peer: Peer, onItemCompleted: @escaping @MainActor (Result<Void, TransferSendError>) -> Void) -> [Progress]
    /// Goes on with everything an earlier launch of the app didn't finish
    /// sending to `peer`. Returns the progress of each item, like `sendFiles`.
    func resumeSends(to peer: Peer, onItemCompleted: @escaping @MainActor (Result<Void, TransferSendError>) -> Void) -> [Progress]
    /// Stops waiting for the rest of an incoming batch nothing arrives for.
    /// True when what's here is kept: the batch then starts again, with those
    /// items, once more arrives.
    func setAside(transferID: String) -> Bool
    /// The app left the screen or came back.
    func setInBackground(_ isInBackground: Bool)
    /// Whether files between two devices with the app are encrypted on a shared
    /// network. They are when either of the two wants it. Everything that goes
    /// over the connection between them always is; a browser never can.
    func setEncryptsFiles(_ encrypts: Bool)
    func sendContact(data: Data, to peer: Peer)
    func sendPing(to peer: Peer)
    func sendPong(to peer: Peer)
    func acceptInvitation(from peer: Peer)
    func declineInvitation(from peer: Peer)
    /// Starts working out a code with `peer` that both people can compare.
    func compareKeys(with peer: Peer)
    /// Tells `peer` whether the codes are the same.
    func answerComparison(_ matches: Bool, to peer: Peer)
    /// Scans for nearby peers again, so `didDiscover` reports every peer that
    /// is still advertising. Existing connections are unaffected.
    func refreshDiscovery()
}

extension NearbySessionService {
    public var isReceiving: Bool { false }
    public func cancelConnection(to peer: Peer) {}
    public func disconnect(from peer: Peer) {}
    public func refreshDiscovery() {}
    public func sendMedia(_ files: [MediaFileToSend], to peer: Peer, onItemCompleted: @escaping @MainActor (Result<Void, TransferSendError>) -> Void) -> [Progress] { [] }
    public func sendFiles(_ files: [FileToSend], to peer: Peer, onItemCompleted: @escaping @MainActor (Result<Void, TransferSendError>) -> Void) -> [Progress] { [] }
    public func resumeSends(to peer: Peer, onItemCompleted: @escaping @MainActor (Result<Void, TransferSendError>) -> Void) -> [Progress] { [] }
    public func setAside(transferID: String) -> Bool { false }
    public func setInBackground(_ isInBackground: Bool) {}
    public func setEncryptsFiles(_ encrypts: Bool) {}
    public func sendContact(data: Data, to peer: Peer) {}
    public func sendPing(to peer: Peer) {}
    public func sendPong(to peer: Peer) {}
    public func compareKeys(with peer: Peer) {}
    public func answerComparison(_ matches: Bool, to peer: Peer) {}
}
