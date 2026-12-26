import Domain
import Foundation

nonisolated struct ReceivedFileTransfer: Identifiable {
    let senderName: String
    let files: [ReceivedFile]
    /// Its history entry, whether or not it is kept.
    let record: TransferRecord

    var id: UUID { record.id }
    /// The history's copies: they carry the real names. The received files if
    /// any couldn't be copied.
    var previewURLs: [URL] {
        record.attachmentURLs.count == files.count ? record.attachmentURLs : files.map(\.url)
    }
}
