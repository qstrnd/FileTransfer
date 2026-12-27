import CoreUtilities
import Domain
import Foundation
import OSLog

private let log = Logger(subsystem: "com.qstrnd.FileTransfer", category: "SendFile")

/// Sends documents to every connected peer, keeping their original names,
/// and caches copies for history. Progress, Cancel and Retry are
/// `OutgoingSends`'.
@MainActor
final class SendFileUseCase {

    private let session: any NearbySessionService
    private let attachmentCache: any AttachmentCacheGate
    private let sends: OutgoingSends

    init(session: any NearbySessionService, sends: OutgoingSends, attachmentCache: any AttachmentCacheGate) {
        self.session = session
        self.sends = sends
        self.attachmentCache = attachmentCache
    }

    func send(_ urls: [URL], to peers: [Peer]) {
        guard !urls.isEmpty, !peers.isEmpty else { return }
        let total = urls.count
        // Clean up iOS file-picker temp-name prefix (fp_<UUID>_OriginalName.pdf → OriginalName.pdf)
        // so the original filename is preserved both in the wire format and in the cache.
        let cleanNames = urls.map { Self.cleanFileName($0) }
        let files = urls.enumerated().map { idx, url in
            FileToSend(url: url, name: cleanNames[idx], index: idx, total: total, isFolder: url.isDirectory)
        }

        let srcURLs = urls
        let detail = total == 1 ? cleanNames[0]
            : files.contains(where: \.isFolder) ? String(localized: "\(total) items") : String(localized: "\(total) files")
        let names: [String?] = cleanNames
        let recordID = UUID()

        sends.start(
            detail,
            to: peers,
            itemsPerPeer: files.count,
            recordID: recordID,
            log: log,
            makeRecord: { [attachmentCache] in
                async let bytes = attachmentCache.fileBytes(for: srcURLs)
                let cachedURLs = await attachmentCache.cache(srcURLs, names: names, forRecord: recordID)
                let totalBytes = await bytes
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
        sends.resume(to: peer, log: log) { [session] peer, onItemCompleted in
            session.resumeSends(to: peer, onItemCompleted: onItemCompleted)
        }
    }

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
