import Foundation

/// A batch on its way to one device, as kept on disk until that device has all
/// of it, so it can go on after a dropped connection or a restart.
public nonisolated struct UnfinishedSend: Codable, Sendable, Identifiable {
    public struct Item: Codable, Sendable {
        public let info: IncomingTransferItemInfo
        /// Name of the file in the batch's folder.
        public let file: String
        public let size: Int64
        public var sha256Hex: String?
        public var isDelivered = false

        public init(
            info: IncomingTransferItemInfo,
            file: String,
            size: Int64,
            sha256Hex: String? = nil,
            isDelivered: Bool = false
        ) {
            self.info = info
            self.file = file
            self.size = size
            self.sha256Hex = sha256Hex
            self.isDelivered = isDelivered
        }
    }

    /// The batch's transfer ID.
    public let id: String
    public private(set) var peerID: UUID
    public let peerName: String
    public var items: [Item]
    /// Where and how the device could last be reached.
    /// Nil when it went over the connection.
    public var endpoint: PeerEndpoint?
    public var pass: UploadPass?
    /// Cancelled while the device was away; it still has to be told.
    public var isCancelled = false
    public var lastChange: Date

    public init(
        id: String,
        peerID: UUID,
        peerName: String,
        items: [Item],
        endpoint: PeerEndpoint?,
        pass: UploadPass? = nil,
        isCancelled: Bool = false,
        lastChange: Date
    ) {
        self.id = id
        self.peerID = peerID
        self.peerName = peerName
        self.items = items
        self.endpoint = endpoint
        self.pass = pass
        self.isCancelled = isCancelled
        self.lastChange = lastChange
    }

    /// Earlier versions knew the device by a random ID.
    public var withIDFromKey: UnfinishedSend {
        var copy = self
        if let id = pass.flatMap({ UUID(deviceKey: $0.serverKey) }) { copy.peerID = id }
        return copy
    }

    public func isExpired(now: Date) -> Bool { now.timeIntervalSince(lastChange) > PartialTransfer.keptFor }
}

/// Keeps unfinished sends and their files.
@MainActor
public protocol UnfinishedSendGate: AnyObject {
    /// The unfinished sends of earlier, without the ones that got too old.
    func all() -> [UnfinishedSend]
    func save(_ send: UnfinishedSend)
    /// Forgets the send and deletes its files.
    func remove(_ id: String)
    /// Puts a file by for the send, named `name`, and returns where it is now.
    /// The original may go away after this.
    func keep(_ file: URL, as name: String, for id: String) async throws -> URL
    func url(of item: UnfinishedSend.Item, in id: String) -> URL
    /// Writes a piece of `file` into a file of its own, for an upload.
    func cut(_ range: Range<Int64>, of file: URL, for id: String) async throws -> (url: URL, sha256Hex: String)
}
