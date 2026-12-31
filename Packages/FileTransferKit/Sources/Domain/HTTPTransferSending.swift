import Foundation

/// Orchestrates a batch of media/file uploads to one peer: checksums, per-item
/// retries, changing the route when one doesn't work, and honest terminal
/// outcomes.
///
/// `onItemCompleted` fires exactly once per file with its terminal outcome,
/// regardless of which transport ultimately carried it.
@MainActor
public protocol HTTPTransferSending: AnyObject {
    /// Local identity stamped into upload headers; set when the session starts.
    func setLocalIdentity(deviceID: UUID)

    /// True when no batches are in flight. Together with `onIdle` this lets
    /// the facade defer session teardown until outgoing transfers finish.
    var isIdle: Bool { get }
    /// True while a batch waits for its peer to come back.
    var hasPausedSends: Bool { get }
    /// Fired once each time the last in-flight batch reaches a terminal state.
    var onIdle: (@MainActor () -> Void)? { get set }

    /// Fired when the system woke the app because uploads ended.
    var onWake: (@MainActor () -> Void)? { get set }
    /// Bytes of everything that's being sent, and how many arrived.
    var bytesOnTheWay: (sent: Int64, total: Int64) { get }

    /// Encrypts files even for devices that take them without. Those on their
    /// way already finish as they are.
    var encryptsFiles: Bool { get set }
    /// The app may be suspended soon: hands the system as much as it can.
    func setInBackground(_ isInBackground: Bool)
    /// `peer` is connected and accepts uploads: paused batches go on.
    func peerReady(_ peer: Peer)
    /// Pauses everything for `peer` until it's connected again.
    func hold(_ peer: Peer)
    /// Batches for `peer` an earlier launch of the app didn't finish.
    func unfinished(for peer: Peer) -> [String]
    /// Goes on with one of them. Returns one `Progress` for each file that's
    /// still to be sent.
    func resume(
        _ transferID: String, onItemCompleted: @escaping @MainActor (Result<Void, TransferSendError>) -> Void
    ) -> [Progress]

    /// `peer` says it has this much of an item, for the progress shown.
    func peerReceived(_ bytes: Int64, ofItem itemKey: String, from peer: Peer)

    /// Starts the batch and synchronously returns one `Progress` per file
    /// (the same objects the existing send UI polls, surviving retries and
    /// changes of the route).
    /// - Parameter endpoint: the peer's server. Nil to go over the connection to it.
    func sendMedia(
        _ files: [MediaFileToSend], to peer: Peer, endpoint: PeerEndpoint?,
        onItemCompleted: @escaping @MainActor (Result<Void, TransferSendError>) -> Void
    ) -> [Progress]

    func sendFiles(
        _ files: [FileToSend], to peer: Peer, endpoint: PeerEndpoint?,
        onItemCompleted: @escaping @MainActor (Result<Void, TransferSendError>) -> Void
    ) -> [Progress]
}

extension HTTPTransferSending {
    public var encryptsFiles: Bool { get { true } set {} }
    public var hasPausedSends: Bool { false }
    public var onWake: (@MainActor () -> Void)? { get { nil } set {} }
    public var bytesOnTheWay: (sent: Int64, total: Int64) { (0, 0) }
    public func setInBackground(_ isInBackground: Bool) {}
    public func peerReady(_ peer: Peer) {}
    public func hold(_ peer: Peer) {}
    public func unfinished(for peer: Peer) -> [String] { [] }
    public func resume(
        _ transferID: String, onItemCompleted: @escaping @MainActor (Result<Void, TransferSendError>) -> Void
    ) -> [Progress] { [] }
}

/// What transfers use the connection to a peer for.
@MainActor
public protocol PeerTransferLink: AnyObject {
    /// Uploads to connected devices, for when their server can't be reached.
    var uploads: any FileUploadGate { get }
    /// Someone uploads to this device over the connection.
    var onUpload: (@MainActor (any UploadConnection) -> Void)? { get set }
    /// Where this device takes files without encryption, for connected devices
    /// to know. Nil when it doesn't.
    var plainUploadPort: UInt16? { get set }
    /// Tells `peer` the sender gave up on `transferID`, so it drops the items
    /// it already has instead of waiting for the rest.
    func abandonTransfer(_ transferID: String, to peer: Peer)
    /// Tells `peer` how much of an item it's sending has arrived here.
    func reportReceived(_ bytes: Int64, ofItem itemKey: String, to peer: Peer)
}

/// A connection to nearby devices that can also carry uploads.
public typealias PeerConnectionService = NearbySessionService & PeerTransferLink
