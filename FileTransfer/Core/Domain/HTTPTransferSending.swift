import Foundation

/// Orchestrates a batch of media/file uploads to one peer over HTTP:
/// checksums, per-item retries, mid-batch direct fallback, and honest terminal
/// outcomes. The facade routes here when `TransportPolicy` picks HTTP.
///
/// `onItemCompleted` fires exactly once per file with its terminal outcome,
/// regardless of which transport ultimately carried it.
@MainActor
protocol HTTPTransferSending: AnyObject {
    /// Local identity stamped into upload headers; set when the session starts.
    func setLocalIdentity(deviceID: UUID, displayName: String)

    /// True when no batches are in flight. Together with `onIdle` this lets
    /// the facade defer session teardown until outgoing transfers finish.
    var isIdle: Bool { get }
    /// Fired once each time the last in-flight batch reaches a terminal state.
    var onIdle: (@MainActor () -> Void)? { get set }

    /// `peer` says it has this much of an item, for the progress shown.
    func peerReceived(_ bytes: Int64, ofItem itemKey: String, from peer: Peer)

    /// Starts the batch and synchronously returns one `Progress` per file
    /// (the same objects the existing send UI polls, surviving retries and
    /// transport fallback).
    func sendMedia(
        _ files: [MediaFileToSend], to peer: Peer, endpoint: PeerEndpoint,
        onItemCompleted: @escaping @MainActor (Result<Void, TransferSendError>) -> Void
    ) -> [Progress]

    func sendFiles(
        _ files: [FileToSend], to peer: Peer, endpoint: PeerEndpoint,
        onItemCompleted: @escaping @MainActor (Result<Void, TransferSendError>) -> Void
    ) -> [Progress]
}

/// What the coordinator needs from the peer connection for mid-batch fallback:
/// transferID-preserving bulk sends, so the receiver keeps accumulating the
/// batch's remaining items under the ID the HTTP-delivered ones already used.
@MainActor
protocol DirectBatchSending: AnyObject {
    func sendMedia(_ files: [MediaFileToSend], to peer: Peer, transferID: String, onItemCompleted: @escaping @MainActor (Result<Void, TransferSendError>) -> Void) -> [Progress]
    func sendFiles(_ files: [FileToSend], to peer: Peer, transferID: String, onItemCompleted: @escaping @MainActor (Result<Void, TransferSendError>) -> Void) -> [Progress]
    /// Tells `peer` the sender gave up on `transferID`, so it drops the items
    /// it already has instead of waiting for the rest.
    func abandonTransfer(_ transferID: String, to peer: Peer)
    /// Tells `peer` how much of an item it's sending has arrived here.
    func reportReceived(_ bytes: Int64, ofItem itemKey: String, to peer: Peer)
}

extension DirectBatchSending {
    func reportReceived(_ bytes: Int64, ofItem itemKey: String, to peer: Peer) {}
}

/// A connection to nearby devices that can also carry a batch the HTTP path gave up on.
typealias PeerConnectionService = NearbySessionService & DirectBatchSending
