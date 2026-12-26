import Domain
import Foundation
import OSLog

private let log = Logger(subsystem: "com.qstrnd.FileTransfer", category: "SendMedia")

/// Sends photos and videos: flattens MediaItems (including Live Photo pairs)
/// into a file list, sends it to every connected peer, and caches attachment
/// copies for history. Progress, Cancel and Retry are `OutgoingSends`'.
@MainActor
final class SendMediaUseCase {

    private let session: any NearbySessionService
    private let attachmentCache: any AttachmentCacheGate
    private let sends: OutgoingSends

    init(session: any NearbySessionService, sends: OutgoingSends, attachmentCache: any AttachmentCacheGate) {
        self.session = session
        self.sends = sends
        self.attachmentCache = attachmentCache
    }

    // MARK: - Intents

    func send(_ items: [MediaItem], to peers: [Peer]) {
        guard !items.isEmpty, !peers.isEmpty else { return }

        let logicalTotal = items.count
        var files: [MediaFileToSend] = []
        for (idx, item) in items.enumerated() {
            if let lpVideoURL = item.livePhotoVideoURL {
                files.append(MediaFileToSend(
                    url: item.fileURL, logicalIndex: idx, logicalTotal: logicalTotal,
                    kind: .livePhotoStill, suggestedName: item.fileName
                ))
                files.append(MediaFileToSend(
                    url: lpVideoURL, logicalIndex: idx, logicalTotal: logicalTotal,
                    kind: .livePhotoVideo, suggestedName: nil
                ))
            } else {
                files.append(MediaFileToSend(
                    url: item.fileURL, logicalIndex: idx, logicalTotal: logicalTotal,
                    kind: .regular, suggestedName: item.fileName
                ))
            }
        }

        // Compute size from source URLs before they might be moved/cleaned up.
        let srcURLs = items.map(\.fileURL)
        let totalBytes = attachmentCache.fileBytes(for: srcURLs)
        let detail = items.count == 1
            ? (items[0].fileName ?? String(localized: "\(1) photos"))
            : String(localized: "\(items.count) photos")
        let names: [String?] = items.map { item in
            guard let base = item.fileName else { return nil }
            let ext = item.fileURL.pathExtension.lowercased()
            return ext.isEmpty ? base : "\(base).\(ext)"
        }
        let recordID = UUID()

        sends.start(
            detail,
            to: peers,
            itemsPerPeer: files.count,
            recordID: recordID,
            log: log,
            makeRecord: { [attachmentCache] in
                let cachedURLs = await attachmentCache.cache(srcURLs, names: names, forRecord: recordID)
                return TransferRecord(
                    id: recordID,
                    peers: peers,
                    direction: .sent,
                    type: .photo,
                    detail: detail,
                    attachmentURLs: cachedURLs,
                    fileBytes: totalBytes > 0 ? totalBytes : nil
                )
            },
            send: { [session] peer, onItemCompleted in
                session.sendMedia(files, to: peer, onItemCompleted: onItemCompleted)
            }
        )
    }
}
