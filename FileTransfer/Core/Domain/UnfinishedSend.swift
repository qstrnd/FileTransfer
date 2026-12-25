import Foundation

/// A batch on its way to one device, as kept on disk until that device has all
/// of it, so it can go on after a dropped connection or a restart.
nonisolated struct UnfinishedSend: Codable, Sendable, Identifiable {
    struct Item: Codable, Sendable {
        let info: IncomingTransferItemInfo
        /// Name of the file in the batch's folder.
        let file: String
        let size: Int64
        var sha256Hex: String?
        var isDelivered = false
    }

    /// The batch's transfer ID.
    let id: String
    let peerID: UUID
    let peerName: String
    var items: [Item]
    /// Where and how the device could last be reached.
    var endpoint: PeerEndpoint
    var pass: UploadPass?
    /// Cancelled while the device was away; it still has to be told.
    var isCancelled = false
    var lastChange: Date

    func isExpired(now: Date) -> Bool { now.timeIntervalSince(lastChange) > PartialTransfer.keptFor }
}

/// Keeps unfinished sends and their files.
@MainActor
protocol UnfinishedSendGate: AnyObject {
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
