import CoreSystemInterfaces
import Domain
import Foundation
import Observation
import OSLog

private let log = Logger(subsystem: "com.qstrnd.FileTransfer", category: "SendFile")

/// Sends documents to every connected peer, keeping their original names,
/// and caches copies for history. Progress, Cancel and Retry are
/// `OutgoingBatchSender`'s.
@Observable
@MainActor
final class SendFileUseCase {

    var outgoingTransfer: OutgoingBatchTransfer? { sender.transfer }
    var retryablePeerIDs: Set<Peer.ID> { sender.retryablePeerIDs }
    /// See `OutgoingBatchSender.onEnd`.
    var onEnd: (Bool) -> Void {
        get { sender.onEnd }
        set { sender.onEnd = newValue }
    }

    private let session: any NearbySessionService
    private let attachmentCache: any AttachmentCacheGate
    private let sender: OutgoingBatchSender

    init(
        session: any NearbySessionService,
        history: any TransferHistoryGate,
        attachmentCache: any AttachmentCacheGate,
        haptics: any HapticsGate
    ) {
        self.session = session
        self.attachmentCache = attachmentCache
        self.sender = OutgoingBatchSender(
            history: history, attachmentCache: attachmentCache, haptics: haptics, log: log
        )
    }

    func send(_ urls: [URL], to peers: [Peer]) {
        guard !urls.isEmpty, !peers.isEmpty else { return }
        let total = urls.count
        // Clean up iOS file-picker temp-name prefix (fp_<UUID>_OriginalName.pdf → OriginalName.pdf)
        // so the original filename is preserved both in the wire format and in the cache.
        let cleanNames = urls.map { Self.cleanFileName($0) }
        let files = urls.enumerated().map { idx, url in
            FileToSend(url: url, name: cleanNames[idx], index: idx, total: total)
        }

        let srcURLs = urls
        let totalBytes = attachmentCache.fileBytes(for: srcURLs)
        let detail = total == 1 ? cleanNames[0] : String(localized: "\(total) files")
        let names: [String?] = cleanNames
        let recordID = UUID()

        sender.start(
            to: peers,
            itemsPerPeer: files.count,
            recordID: recordID,
            makeRecord: { [attachmentCache] in
                let cachedURLs = await attachmentCache.cache(srcURLs, names: names, forRecord: recordID)
                return TransferRecord(
                    id: recordID,
                    peers: peers,
                    direction: .sent,
                    type: .file,
                    detail: detail,
                    attachmentURLs: cachedURLs,
                    fileBytes: totalBytes > 0 ? totalBytes : nil
                )
            },
            send: { [session] peer, onItemCompleted in
                session.sendFiles(files, to: peer, onItemCompleted: onItemCompleted)
            }
        )
    }

    /// Goes on with what an earlier launch of the app didn't finish sending to `peer`.
    func resumeUnfinished(to peer: Peer) {
        sender.resume(to: peer) { [session] peer, onItemCompleted in
            session.resumeSends(to: peer, onItemCompleted: onItemCompleted)
        }
    }

    func cancel() { sender.cancel() }
    func retry(connected: [Peer]) { sender.retry(connected: connected) }
    func dismiss() { sender.dismiss() }

    // MARK: - Private

    /// Strips the iOS file-picker temp prefix `fp_<UUID>_` from a URL's last path component.
    /// Example: `fp_0E9F2AB0-9A09-46B2-A06F-088F6EA8660E_Report.pdf` → `Report.pdf`
    private nonisolated static func cleanFileName(_ url: URL) -> String {
        let raw = url.lastPathComponent
        // Pattern: fp_ + standard UUID (8-4-4-4-12 hex + hyphens) + _
        let uuidPattern = "[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}"
        if let range = raw.range(of: "^fp_\(uuidPattern)_", options: .regularExpression),
           !raw[range.upperBound...].isEmpty {
            return String(raw[range.upperBound...])
        }
        return raw.isEmpty ? "file" : raw
    }
}
