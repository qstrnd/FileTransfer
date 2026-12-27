import CoreUtilities
import Foundation

/// What this device has of a batch another one is sending. Kept on disk until
/// the batch is whole, so it can go on after a dropped connection or a restart.
public nonisolated struct PartialTransfer: Codable, Sendable {
    public struct Item: Codable, Sendable {
        public let info: IncomingTransferItemInfo
        /// Nil until the sender says so: it can start before it has read all
        /// of a large file.
        public var sha256Hex: String?
        /// Of the bytes as they came in, when they all came in one go.
        public var arrivedSHA256Hex: String?
        public let size: Int64
        public var received = ByteRangeSet()
        /// All there, and its checksum was right.
        public var isComplete = false

        public init(
            info: IncomingTransferItemInfo,
            sha256Hex: String?,
            size: Int64,
            received: ByteRangeSet = ByteRangeSet(),
            isComplete: Bool = false
        ) {
            self.info = info
            self.sha256Hex = sha256Hex
            self.size = size
            self.received = received
            self.isComplete = isComplete
        }
    }

    /// Unfinished batches are kept this long after the last byte.
    public static let keptFor: TimeInterval = 24 * 60 * 60

    public let id: String
    public let senderID: UUID
    public let senderName: String
    public var items: [String: Item] = [:]
    /// Digests of the upload tokens that were good when they were used for this
    /// batch: whoever began it may finish it, also after the connection that
    /// gave out the token is gone.
    public var tokens: Set<String> = []
    /// Handed over in full. The files are gone; the rest is kept to recognise
    /// an item that's sent again.
    public var isFinished = false
    public var lastChange: Date

    public init(
        id: String,
        senderID: UUID,
        senderName: String,
        items: [String: Item] = [:],
        tokens: Set<String> = [],
        isFinished: Bool = false,
        lastChange: Date
    ) {
        self.id = id
        self.senderID = senderID
        self.senderName = senderName
        self.items = items
        self.tokens = tokens
        self.isFinished = isFinished
        self.lastChange = lastChange
    }

    /// Every item is here, and every Live Photo has its video.
    public var isWhole: Bool {
        guard let total = items.values.first?.info.total else { return false }
        let done = items.values.filter(\.isComplete).map(\.info)
        let videos = Set(done.filter { $0.kind == .livePhotoVideo }.map(\.index))
        let shown = done.filter { $0.kind != .livePhotoVideo }
        return Set(shown.map(\.index)).count == total
            && shown.allSatisfy { $0.kind != .livePhotoStill || videos.contains($0.index) }
    }

    /// Whether `info` can be one of this batch's items. The first one settles
    /// how many there are, and once they're all here the batch is closed: its
    /// upload token still works then, but only to hear what has arrived.
    public func takes(_ info: IncomingTransferItemInfo) -> Bool {
        guard !isFinished else { return false }
        return items.values.allSatisfy { known in
            guard known.info.total == info.total, known.info.payload == info.payload else { return false }
            guard known.info.index == info.index, known.info.kind != info.kind else { return true }
            // Only a Live Photo is two files.
            return Set([known.info.kind, info.kind]) == [.livePhotoStill, .livePhotoVideo]
        }
    }

    public func isExpired(now: Date) -> Bool { now.timeIntervalSince(lastChange) > Self.keptFor }
}
