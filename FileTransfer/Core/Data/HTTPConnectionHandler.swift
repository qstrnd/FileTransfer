import CryptoKit
import Foundation
import Network
import OSLog

/// Tracks which transfer items have been fully received so duplicate uploads
/// (retries after a lost 200) can be answered 409 without re-reading the body.
/// Thread-safe: consulted directly from connection queues and the main actor.
nonisolated final class TransferReceptionLedger: @unchecked Sendable {
    private let lock = NSLock()
    private var completedKeys: Set<String> = []
    private var startedTransferIDs: Set<String> = []

    func isCompleted(itemKey: String) -> Bool {
        lock.withLock { completedKeys.contains(itemKey) }
    }

    func markCompleted(itemKey: String) {
        lock.withLock { _ = completedKeys.insert(itemKey) }
    }

    /// Returns true the first time a transferID is seen (drives "did start receiving").
    func markStarted(transferID: String) -> Bool {
        lock.withLock { startedTransferIDs.insert(transferID).inserted }
    }

    func reset() {
        lock.withLock {
            completedKeys.removeAll()
            startedTransferIDs.removeAll()
        }
    }
}

/// Handles a single inbound upload connection: parses the HTTP head, streams
/// the body straight to a temp file (never buffered in memory) while feeding
/// an incremental SHA-256, verifies the digest, and writes the response.
///
/// One instance per NWConnection. All mutable state is confined to the
/// connection's serial queue; the completion callback is invoked exactly once.
nonisolated final class HTTPConnectionHandler: @unchecked Sendable {
    nonisolated private static let log = Logger(subsystem: "com.qstrnd.FileTransfer", category: "HTTPServer")

    enum Outcome: Sendable {
        /// Item verified and stored; deliver to the app.
        case delivered(IncomingTransferItemInfo, TransferHTTPHeaders.Sender, URL)
        /// Head parsed but item already fully received (sender retry) — answered 409.
        case duplicate(IncomingTransferItemInfo)
        /// Anything that ended without a stored item (malformed, checksum, I/O, timeout, cancel).
        case failed(String)
    }

    private static let maxHeadBytes = 16 * 1024
    private static let chunkSize = 256 * 1024
    private static let idleTimeout: TimeInterval = 30

    private let connection: NWConnection
    private let queue: DispatchQueue
    private let ledger: TransferReceptionLedger
    private let authorizer: any UploadAuthorizing
    private let onFinish: @Sendable (HTTPConnectionHandler, Outcome) -> Void
    /// Fired once, right after the head parses and the item is accepted —
    /// before body bytes stream in — so the server can bump its in-flight
    /// count and announce the transfer's start as soon as it begins (vital for a single large file whose
    /// only item would otherwise announce nothing until fully received).
    /// `firstOfTransfer` is true for the first announcing item of a
    /// transferID (LP companion videos never claim it, like the direct path).
    private let onBodyStart: @Sendable (HTTPConnectionHandler, IncomingTransferItemInfo, TransferHTTPHeaders.Sender, _ firstOfTransfer: Bool) -> Void

    /// Fired a few times a second with the bytes stored so far.
    private let onProgress: @Sendable (IncomingTransferItemInfo, TransferHTTPHeaders.Sender, Int64) -> Void

    // Confined to `queue` (all connection callbacks and timers run there).
    private var headBuffer = Data()
    private var item: IncomingTransferItemInfo?
    private var sender: TransferHTTPHeaders.Sender?
    private var expectedDigest = ""
    private var expectedBytes: Int64 = 0
    private var receivedBytes: Int64 = 0
    private var hasher = SHA256()
    private var fileHandle: FileHandle?
    private var destinationURL: URL?
    private var finished = false
    private var idleTimer: DispatchSourceTimer?
    private var bodyStarted = false
    private var pace = ReportPace()

    init(
        connection: NWConnection,
        queue: DispatchQueue,
        ledger: TransferReceptionLedger,
        authorizer: any UploadAuthorizing,
        onBodyStart: @escaping @Sendable (HTTPConnectionHandler, IncomingTransferItemInfo, TransferHTTPHeaders.Sender, _ firstOfTransfer: Bool) -> Void,
        onProgress: @escaping @Sendable (IncomingTransferItemInfo, TransferHTTPHeaders.Sender, Int64) -> Void = { _, _, _ in },
        onFinish: @escaping @Sendable (HTTPConnectionHandler, Outcome) -> Void
    ) {
        self.connection = connection
        self.queue = queue
        self.ledger = ledger
        self.authorizer = authorizer
        self.onProgress = onProgress
        self.onBodyStart = onBodyStart
        self.onFinish = onFinish
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .failed(let error):
                finish(.failed("connection failed: \(error)"), response: nil)
            case .cancelled:
                if !finished {
                    finished = true
                    cleanupPartialFile()
                    onFinish(self, .failed("connection cancelled"))
                }
            default:
                break
            }
        }
        resetIdleTimer()
        connection.start(queue: queue)
        receiveHead()
    }

    func cancel() {
        queue.async { [self] in
            finish(.failed("server stopping"), response: nil)
        }
    }

    // MARK: - Head

    private func receiveHead() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: Self.chunkSize) { [weak self] data, _, isComplete, error in
            guard let self, !finished else { return }
            resetIdleTimer()
            if let error {
                finish(.failed("receive error in head: \(error)"), response: nil)
                return
            }
            if let data { headBuffer.append(data) }

            if let terminator = HTTPRequestHead.headTerminatorRange(in: headBuffer) {
                let headData = headBuffer.subdata(in: headBuffer.startIndex..<terminator.lowerBound)
                let bodyPrefix = headBuffer.subdata(in: terminator.upperBound..<headBuffer.endIndex)
                headBuffer = Data()
                processHead(headData, bodyPrefix: bodyPrefix)
            } else if headBuffer.count > Self.maxHeadBytes {
                finish(.failed("head too large"), response: .badRequest)
            } else if isComplete {
                finish(.failed("connection closed before head completed"), response: nil)
            } else {
                receiveHead()
            }
        }
    }

    private func processHead(_ headData: Data, bodyPrefix: Data) {
        guard let head = HTTPRequestHead(parsing: headData) else {
            finish(.failed("malformed request head"), response: .badRequest)
            return
        }
        guard head.method == "PUT", head.path == "/v1/transfer" else {
            finish(.failed("unsupported \(head.method) \(head.path)"), response: .notFound)
            return
        }
        guard let decoded = TransferHTTPHeaders.decode(head.headers) else {
            finish(.failed("missing/invalid X-FT headers"), response: .badRequest)
            return
        }
        // Only peers with a live, user-accepted connection hold a token;
        // anyone else on the network is refused before a byte is stored.
        guard authorizer.isAuthorized(token: TransferHTTPHeaders.authToken(in: head.headers),
                                      from: decoded.sender.deviceID) else {
            finish(.failed("unauthorized upload from \(decoded.sender.deviceID)"), response: .forbidden)
            return
        }
        guard let length = head.contentLength else {
            finish(.failed("missing Content-Length"), response: .lengthRequired)
            return
        }
        guard Self.hasRoom(for: length) else {
            finish(.failed("not enough free space for \(length) bytes"), response: .payloadTooLarge)
            return
        }

        let itemKey = "\(decoded.item.transferID)/\(decoded.item.index)/\(decoded.item.kind.rawValue)"
        if ledger.isCompleted(itemKey: itemKey) {
            Self.log.info("duplicate item \(itemKey, privacy: .public) — responding 409")
            finish(.duplicate(decoded.item), response: .conflict)
            return
        }

        item = decoded.item
        sender = decoded.sender
        expectedDigest = decoded.sha256Hex
        expectedBytes = length
        receivedBytes = 0
        hasher = SHA256()

        // Same naming convention as the direct receive path (incl. the _lpv tag).
        let kindTag = decoded.item.kind == .livePhotoVideo ? "_lpv" : ""
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent(
            "http_recv_\(decoded.item.transferID)_\(decoded.item.index)\(kindTag)_\(UUID().uuidString.prefix(8)).\(decoded.item.fileExtension)"
        )
        FileManager.default.createFile(atPath: dest.path, contents: nil)
        guard let handle = try? FileHandle(forWritingTo: dest) else {
            finish(.failed("cannot open destination file"), response: .serverError)
            return
        }
        destinationURL = dest
        fileHandle = handle
        bodyStarted = true
        // Announce the transfer as soon as its first item starts arriving.
        // LP companion videos never announce (like the direct path), so they must not
        // consume the transfer's one "first item" flag.
        let isFirst = decoded.item.kind != .livePhotoVideo
            && ledger.markStarted(transferID: decoded.item.transferID)
        onBodyStart(self, decoded.item, decoded.sender, isFirst)

        Self.log.info("receiving \(itemKey, privacy: .public) \(length) bytes")
        if !bodyPrefix.isEmpty {
            consumeBody(bodyPrefix, isComplete: false)
        } else if expectedBytes == 0 {
            finalizeBody()
        } else {
            receiveBody()
        }
    }

    // MARK: - Body

    private func receiveBody() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: Self.chunkSize) { [weak self] data, _, isComplete, error in
            guard let self, !finished else { return }
            resetIdleTimer()
            if let error {
                finish(.failed("receive error in body: \(error)"), response: nil)
                return
            }
            consumeBody(data ?? Data(), isComplete: isComplete)
        }
    }

    private func consumeBody(_ data: Data, isComplete: Bool) {
        if !data.isEmpty {
            // Ignore any bytes past the declared length (pipelining is unsupported).
            let remaining = expectedBytes - receivedBytes
            let usable = data.count <= remaining ? data : data.prefix(Int(remaining))
            do {
                try fileHandle?.write(contentsOf: usable)
            } catch {
                finish(.failed("file write failed: \(error)"), response: .serverError)
                return
            }
            hasher.update(data: usable)
            receivedBytes += Int64(usable.count)
            if let item, let sender, pace.isDue() { onProgress(item, sender, receivedBytes) }
        }

        if receivedBytes >= expectedBytes {
            finalizeBody()
        } else if isComplete {
            finish(.failed("connection closed mid-body (\(receivedBytes)/\(expectedBytes))"), response: nil)
        } else {
            receiveBody()
        }
    }

    private func finalizeBody() {
        try? fileHandle?.close()
        fileHandle = nil

        let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        guard digest == expectedDigest else {
            Self.log.error("checksum mismatch: got \(digest, privacy: .public) expected \(self.expectedDigest, privacy: .public)")
            finish(.failed("checksum mismatch"), response: .unprocessable)
            return
        }

        guard let item, let sender, let destinationURL else {
            finish(.failed("internal state missing at finalize"), response: .serverError)
            return
        }
        let itemKey = "\(item.transferID)/\(item.index)/\(item.kind.rawValue)"
        ledger.markCompleted(itemKey: itemKey)
        Self.log.info("delivered \(itemKey, privacy: .public)")
        finish(.delivered(item, sender, destinationURL), response: .ok)
    }

    // MARK: - Finish / response

    private struct HTTPResponse {
        let status: Int
        let reason: String

        static let ok             = HTTPResponse(status: 200, reason: "OK")
        static let badRequest     = HTTPResponse(status: 400, reason: "Bad Request")
        static let notFound       = HTTPResponse(status: 404, reason: "Not Found")
        static let forbidden      = HTTPResponse(status: 403, reason: "Forbidden")
        static let conflict       = HTTPResponse(status: 409, reason: "Conflict")
        static let payloadTooLarge = HTTPResponse(status: 413, reason: "Content Too Large")
        static let lengthRequired = HTTPResponse(status: 411, reason: "Length Required")
        static let unprocessable  = HTTPResponse(status: 422, reason: "Unprocessable Content")
        static let serverError    = HTTPResponse(status: 500, reason: "Internal Server Error")

        var data: Data {
            Data("HTTP/1.1 \(status) \(reason)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8)
        }
    }

    private func finish(_ outcome: Outcome, response: HTTPResponse?) {
        guard !finished else { return }
        finished = true
        idleTimer?.cancel()
        idleTimer = nil
        try? fileHandle?.close()
        fileHandle = nil
        if case .delivered = outcome {} else { cleanupPartialFile() }

        if let response {
            connection.send(content: response.data, completion: .contentProcessed { [connection] _ in
                connection.cancel()
            })
        } else {
            connection.cancel()
        }
        onFinish(self, outcome)
    }

    /// Keeps a safety margin so a peer can't fill the disk.
    private static let freeSpaceReserve: Int64 = 500 * 1024 * 1024

    private static func hasRoom(for length: Int64) -> Bool {
        let values = try? FileManager.default.temporaryDirectory
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        guard let available = values?.volumeAvailableCapacityForImportantUsage else { return true }
        return length <= available - freeSpaceReserve
    }

    private func cleanupPartialFile() {
        if let destinationURL {
            try? FileManager.default.removeItem(at: destinationURL)
        }
        destinationURL = nil
    }

    private func resetIdleTimer() {
        idleTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + Self.idleTimeout)
        timer.setEventHandler { [weak self] in
            self?.finish(.failed("idle timeout"), response: nil)
        }
        timer.resume()
        idleTimer = timer
    }
}
