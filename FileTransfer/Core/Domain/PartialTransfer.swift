import Foundation

/// What this device has of a batch another one is sending. Kept on disk until
/// the batch is whole, so it can go on after a dropped connection or a restart.
nonisolated struct PartialTransfer: Codable, Sendable {
    struct Item: Codable, Sendable {
        let info: IncomingTransferItemInfo
        let sha256Hex: String
        let size: Int64
        var received = ByteRangeSet()
        /// All there, and its checksum was right.
        var isComplete = false
    }

    /// Unfinished batches are kept this long after the last byte.
    static let keptFor: TimeInterval = 24 * 60 * 60

    let id: String
    let senderID: UUID
    let senderName: String
    var items: [String: Item] = [:]
    /// Digests of the upload tokens that were good when they were used for this
    /// batch: whoever began it may finish it, also after the connection that
    /// gave out the token is gone.
    var tokens: Set<String> = []
    /// Handed over in full. The files are gone; the rest is kept to recognise
    /// an item that's sent again.
    var isFinished = false
    var lastChange: Date

    /// Every item is here, and every Live Photo has its video.
    var isWhole: Bool {
        guard let total = items.values.first?.info.total else { return false }
        let done = items.values.filter(\.isComplete).map(\.info)
        let videos = Set(done.filter { $0.kind == .livePhotoVideo }.map(\.index))
        let shown = done.filter { $0.kind != .livePhotoVideo }
        return Set(shown.map(\.index)).count == total
            && shown.allSatisfy { $0.kind != .livePhotoStill || videos.contains($0.index) }
    }

    func isExpired(now: Date) -> Bool { now.timeIntervalSince(lastChange) > Self.keptFor }
}
