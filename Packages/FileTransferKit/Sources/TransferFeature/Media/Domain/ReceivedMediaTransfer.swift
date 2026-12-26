import Domain
import Foundation

nonisolated struct ReceivedMediaTransfer: Identifiable {
    let senderName: String
    let items: [ReceivedMediaItem]
    /// Its history entry, whether or not it is kept.
    let record: TransferRecord

    var id: UUID { record.id }
    /// See `ReceivedFileTransfer.previewURLs`.
    var previewURLs: [URL] {
        record.attachmentURLs.count == items.count ? record.attachmentURLs : items.map(\.fileURL)
    }
}
