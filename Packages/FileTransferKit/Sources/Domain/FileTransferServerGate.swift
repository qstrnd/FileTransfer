import Foundation

/// Metadata for one incoming transfer item, decoded from
/// request headers, or from the header of a file sent over the connection.
public nonisolated struct IncomingTransferItemInfo: Codable, Sendable, Equatable {
    public enum Payload: String, Codable, Sendable { case media, file }

    public let transferID: String
    public let index: Int
    public let total: Int
    public let payload: Payload
    /// Media only; `.regular` for files.
    public let kind: MediaFileKind
    /// Original filename. For media: base name without extension (optional).
    /// For files: full name (required by the wire format).
    public let fileName: String?
    /// Lowercase extension without dot; used to name the received temp file.
    public let fileExtension: String
    /// The file is an archive of a folder, to be unpacked on arrival. Nil for
    /// anything else, also in what earlier versions kept.
    public let isFolder: Bool?

    public init(
        transferID: String,
        index: Int,
        total: Int,
        payload: Payload,
        kind: MediaFileKind,
        fileName: String?,
        fileExtension: String,
        isFolder: Bool = false
    ) {
        self.transferID = transferID
        self.index = index
        self.total = total
        self.payload = payload
        self.kind = kind
        self.fileName = fileName
        self.fileExtension = fileExtension
        self.isFolder = isFolder ? true : nil
    }

    /// Names the item on both devices.
    public var itemKey: String { "\(transferID)/\(index)/\(kind.rawValue)" }
}

/// Receiving side of the HTTP data plane: a local server peers upload to.
@MainActor
public protocol FileTransferServerGate: AnyObject {
    var delegate: (any FileTransferServerDelegate)? { get set }
    /// Starts listening on a dynamic port and advertises via Bonjour.
    func start()
    /// Stops listening and cancels any in-flight receptions.
    func stop()
    /// Also takes files without encryption, at a port of their own.
    var takesPlainUploads: Bool { get set }
    /// That port, or nil when there is none any more.
    var onPlainPort: (@MainActor (UInt16?) -> Void)? { get set }
    /// Takes an upload that comes over the connection to its sender.
    func receive(_ connection: any UploadConnection)
    /// Uploads arriving right now.
    var activeReceptionCount: Int { get }
    /// True while an upload is arriving, or the next one of an unfinished batch
    /// can be expected any moment.
    var isBusy: Bool { get }
    /// Forgets a batch the sender gave up on.
    func discard(transferID: String, from senderID: UUID)
    /// The app stopped waiting for the rest of a batch. What arrived is kept and
    /// comes again, with the start, once more arrives. False when there's
    /// nothing kept, so the batch can't go on.
    func setAside(transferID: String) -> Bool
    /// `senderID` has to connect again before it can go on with its batches.
    func requireNewToken(from senderID: UUID)
}

@MainActor
public protocol FileTransferServerDelegate: AnyObject {
    /// First item seen for a transferID (items can arrive out of order).
    func serverDidStartReceiving(item: IncomingTransferItemInfo, from peer: Peer)
    /// Item fully received and checksum-verified, stored at `url`.
    func serverDidReceive(item: IncomingTransferItemInfo, at url: URL, from peer: Peer)
    /// `bytes` of the item have arrived so far. Sent a few times a second.
    func serverIsReceiving(item: IncomingTransferItemInfo, bytes: Int64, of size: Int64, from peer: Peer)
    /// `isBusy` may have changed (drives background task lifetime).
    func serverReceptionActivityChanged()
}
