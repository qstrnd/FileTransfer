import CoreNetworking
import CoreUtilities
import CryptoKit
import Domain
import Foundation
import OSLog

/// Handles a single inbound upload: parses the HTTP head, streams
/// the body straight to disk (never buffered in memory) while feeding an
/// incremental SHA-256, verifies the digest, and writes the response.
///
/// The body is a whole file or a piece of one (`FilePart`). What arrived before
/// a connection broke off is kept in the `PartialTransferStore`, and a sender
/// can ask which bytes are missing: `GET /v1/transfer/missing`.
///
/// One instance per request. When it's done, the connection goes to a new one
/// (`onNext`): a TLS connection per file would take longer than most photos.
/// All mutable state is confined to the
/// connection's serial queue; the completion callback is invoked exactly once.
nonisolated final class HTTPConnectionHandler: @unchecked Sendable {
    nonisolated private static let log = Logger(subsystem: "com.qstrnd.FileTransfer", category: "HTTPServer")

    enum Outcome: Sendable {
        /// Item verified and stored; deliver to the app.
        case delivered(IncomingTransferItemInfo, TransferHTTPHeaders.Sender, URL)
        /// A piece was stored; the item isn't whole yet.
        case storedPart(IncomingTransferItemInfo, TransferHTTPHeaders.Sender)
        /// Head parsed but item already fully received (sender retry) — answered 409.
        case duplicate(IncomingTransferItemInfo)
        /// A question about what's missing, or a whole file that should be a piece.
        case answered
        /// Anything that ended without a stored item (malformed, checksum, I/O, timeout, cancel).
        case failed(String)
        /// It broke off after bytes of the item had been stored.
        case interrupted(IncomingTransferItemInfo, String)
    }

    private static let maxHeadBytes = 16 * 1024
    private static let chunkSize = 256 * 1024
    private static let idleTimeout: TimeInterval = 30
    /// For all of a request's head, so nobody can hold a connection by sending
    /// a byte now and then before saying who they are.
    private static let headTimeout: TimeInterval = 10
    /// How long a sender whose upload was refused may take to stop.
    private static let lingerTimeout: TimeInterval = 5

    private let connection: any UploadConnection
    private let queue: DispatchQueue
    private let store: PartialTransferStore
    private let authorizer: any UploadAuthorizing
    private let room: StorageRoom
    /// While the body arrives.
    private var claim: StorageRoom.Claim?
    private let onFinish: @Sendable (HTTPConnectionHandler, Outcome) -> Void
    /// The handler of the connection's next request, already at work.
    private let onNext: @Sendable (HTTPConnectionHandler) -> Void
    /// Fired once, right after the head parses and the item is accepted —
    /// before body bytes stream in — so the server can bump its in-flight
    /// count and announce the transfer's start as soon as it begins (vital for a single large file whose
    /// only item would otherwise announce nothing until fully received).
    /// `earlier` is set for the first announcing item of a transferID (LP
    /// companion videos never claim it, like the direct path): the items that
    /// arrived before the batch was interrupted.
    private let onBodyStart: @Sendable (HTTPConnectionHandler, IncomingTransferItemInfo, TransferHTTPHeaders.Sender, _ earlier: [PartialTransferStore.Finished]?) -> Void

    /// Fired a few times a second with the bytes of the item stored so far, and its size.
    private let onProgress: @Sendable (IncomingTransferItemInfo, TransferHTTPHeaders.Sender, Int64, Int64) -> Void

    // Confined to `queue` (all connection callbacks and timers run there).
    private var headBuffer = Data()
    private var item: IncomingTransferItemInfo?
    private var sender: TransferHTTPHeaders.Sender?
    /// Nil when the sender tells it later.
    private var expectedDigest: String?
    /// Of the body, which may be a piece of the file.
    private var expectedBytes: Int64 = 0
    private var part: FilePart?
    /// Where in the file the body starts, and how large the file is.
    private var offset: Int64 = 0
    private var fileSize: Int64 = 0
    private var receivedBytes: Int64 = 0
    private var hasher = SHA256()
    private var fileHandle: FileHandle?
    private var finished = false
    private var idleTimer: DispatchSourceTimer?
    private var bodyStarted = false
    private var pace = ReportPace()
    private var isFirst = true
    private var isQuestion = false
    /// The request is over and the next one may follow on this connection.
    private var isReusable = false

    init(
        connection: any UploadConnection,
        queue: DispatchQueue,
        store: PartialTransferStore,
        authorizer: any UploadAuthorizing,
        room: StorageRoom = .shared,
        onBodyStart: @escaping @Sendable (HTTPConnectionHandler, IncomingTransferItemInfo, TransferHTTPHeaders.Sender, _ earlier: [PartialTransferStore.Finished]?) -> Void,
        onProgress: @escaping @Sendable (IncomingTransferItemInfo, TransferHTTPHeaders.Sender, Int64, Int64) -> Void = { _, _, _, _ in },
        onNext: @escaping @Sendable (HTTPConnectionHandler) -> Void = { _ in },
        onFinish: @escaping @Sendable (HTTPConnectionHandler, Outcome) -> Void
    ) {
        self.onNext = onNext
        self.room = room
        self.connection = connection
        self.queue = queue
        self.store = store
        self.authorizer = authorizer
        self.onProgress = onProgress
        self.onBodyStart = onBodyStart
        self.onFinish = onFinish
    }

    func start() {
        watch()
        resetIdleTimer(Self.headTimeout)
        connection.start(on: queue)
        receiveHead()
    }

    /// Takes over the connection from the handler of the request before.
    private func goOn() {
        isFirst = false
        watch()
        resetIdleTimer()
        receiveHead()
    }

    private func watch() {
        connection.onEnd { [weak self] reason in
            guard let self else { return }
            if let reason {
                finish(.failed("connection failed: \(reason)"), response: nil)
            } else if !finished {
                finished = true
                keepPart()
                report(.failed("connection cancelled"))
            }
        }
    }

    func cancel() {
        queue.async { [self] in
            finish(.failed("server stopping"), response: nil)
        }
    }

    // MARK: - Head

    private func receiveHead() {
        connection.receive(atMost: Self.chunkSize) { [weak self] data, isComplete, error in
            guard let self, !finished else { return }
            if headBuffer.isEmpty { resetIdleTimer(Self.headTimeout) }
            if !isFirst, headBuffer.isEmpty, data?.isEmpty ?? true, error != nil || isComplete {
                // The sender has nothing more.
                finish(.answered, response: nil)
                return
            }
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
        isQuestion = head.method == "GET" && head.path == "/v1/transfer/missing"
        guard isQuestion || (head.method == "PUT" && head.path == "/v1/transfer") else {
            finish(.failed("unsupported \(head.method) \(head.path)"), response: .notFound)
            return
        }
        guard let decoded = TransferHTTPHeaders.decode(head.headers) else {
            finish(.failed("missing/invalid X-FT headers"), response: .badRequest)
            return
        }
        // Only peers with a live, user-accepted connection hold a token;
        // anyone else on the network is refused before a byte is stored.
        // Whoever began a batch may also finish it after that connection ended.
        let senderID = decoded.senderID
        guard let tokenDigest = provenToken(of: head, senderID, decoded.item.transferID) else {
            finish(.failed("unauthorized upload"), response: .forbidden)
            return
        }
        let from = TransferHTTPHeaders.Sender(
            deviceID: senderID,
            displayName: authorizer.name(of: senderID) ?? store.senderName(of: decoded.item.transferID, from: senderID) ?? "")
        let itemKey = decoded.item.itemKey
        let wantsClose = head.headers["connection"]?.lowercased() == "close"
        if isQuestion {
            isReusable = !wantsClose && bodyPrefix.isEmpty
            guard let size = head.headers[TransferHTTPHeaders.size.lowercased()].flatMap(Int64.init), size >= 0 else {
                finish(.failed("question without a size"), response: .badRequest)
                return
            }
            guard let digest = decoded.sha256Hex else {
                finish(.failed("question without a checksum"), response: .badRequest)
                return
            }
            switch store.missing(of: itemKey, sha256Hex: digest, size: size, from: senderID) {
            case .complete: finish(.duplicate(decoded.item), response: .conflict)
            case .checking: finish(.answered, response: .busy)
            case .missing(let ranges): finish(.answered, response: .missing(ranges))
            case .unchecked(let file): check(file, decoded.item, from, response: .conflict)
            }
            return
        }

        guard let length = head.contentLength else {
            finish(.failed("missing Content-Length"), response: .lengthRequired)
            return
        }
        if let text = head.headers[TransferHTTPHeaders.part.lowercased()] {
            guard let digest = head.headers[TransferHTTPHeaders.partSHA256.lowercased()],
                  let part = FilePart(text: text, sha256Hex: digest), Int64(part.range.count) == length else {
                finish(.failed("bad piece"), response: .badRequest)
                return
            }
            self.part = part
        }
        let resumes = head.headers[TransferHTTPHeaders.resumes.lowercased()] == "1"
        guard decoded.sha256Hex != nil || (part == nil && resumes) else {
            finish(.failed("no checksum, and none to follow"), response: .badRequest)
            return
        }
        isReusable = !wantsClose
        fileSize = part?.size ?? length
        offset = part?.range.lowerBound ?? 0
        claim = room.claim(
            length, whole: fileSize - store.receivedCount(of: itemKey, from: senderID),
            of: "\(senderID)/\(itemKey)")
        guard claim != nil else {
            finish(.failed("not enough free space for \(fileSize) bytes"), response: .payloadTooLarge)
            return
        }

        let earlier: [PartialTransferStore.Finished]?
        do {
            let reception = try store.begin(
                decoded.item, from: from, sha256Hex: decoded.sha256Hex, size: fileSize, part: part,
                canResume: resumes, tokenDigest: tokenDigest)
            switch reception {
            case .alreadyComplete:
                Self.log.info("duplicate item \(itemKey, privacy: .public) — responding 409")
                finish(.duplicate(decoded.item), response: .conflict)
                return
            case .hasPart:
                Self.log.info("has a part of \(itemKey, privacy: .public) — responding 416")
                finish(.answered, response: .hasPart)
                return
            case .refused:
                finish(.failed("doesn't belong to its batch"), response: .forbidden)
                return
            case .write(let url, let known):
                let handle = try FileHandle(forWritingTo: url)
                try handle.seek(toOffset: UInt64(offset))
                fileHandle = handle
                earlier = known
            }
        } catch {
            finish(.failed("cannot open destination file: \(error)"), response: .serverError)
            return
        }

        item = decoded.item
        sender = from
        expectedDigest = part?.sha256Hex ?? decoded.sha256Hex
        expectedBytes = length
        receivedBytes = 0
        hasher = SHA256()
        bodyStarted = true
        resetIdleTimer()
        // Announce the transfer as soon as its first item starts arriving.
        onBodyStart(self, decoded.item, from, earlier)

        Self.log.info("receiving \(itemKey, privacy: .public) \(length) bytes")
        if !bodyPrefix.isEmpty {
            consumeBody(bodyPrefix, isComplete: false)
        } else if expectedBytes == 0 {
            finalizeBody()
        } else {
            receiveBody()
        }
    }

    /// The digest of the token the sender showed, or proved to have without
    /// showing it. Nil when it's not a valid one.
    private func provenToken(of head: HTTPRequestHead, _ senderID: UUID, _ transferID: String) -> String? {
        if let proof = TransferHTTPHeaders.proof(in: head.headers) {
            let size = isQuestion ? head.headers[TransferHTTPHeaders.size.lowercased()].flatMap(Int64.init) : head.contentLength
            guard let size else { return nil }
            let known = store.tokenDigests(for: transferID, from: senderID).union([authorizer.tokenDigest(for: senderID)].compactMap(\.self))
            return known.first { UploadProof.isRight(proof, tokenDigest: $0, headers: head.headers, bytes: size) }
        }
        // Everyone on the network could have read it.
        guard connection.isEncrypted, let token = TransferHTTPHeaders.authToken(in: head.headers),
              authorizer.isAuthorized(token: token, from: senderID) || store.isAuthorized(token: token, for: transferID, from: senderID)
        else { return nil }
        return UploadProof.digest(of: token)
    }

    // MARK: - Body

    private func receiveBody() {
        connection.receive(atMost: Self.chunkSize) { [weak self] data, isComplete, error in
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
            if data.count > remaining { isReusable = false }
            do {
                try fileHandle?.write(contentsOf: usable)
            } catch {
                finish(.failed("file write failed: \(error)"), response: .serverError)
                return
            }
            claim?.wrote(Int64(usable.count))
            hasher.update(data: usable)
            let start = offset + receivedBytes
            receivedBytes += Int64(usable.count)
            if let item, let sender {
                let count = store.add(start..<(offset + receivedBytes), to: item.itemKey, from: sender.deviceID)
                if pace.isDue() { onProgress(item, sender, count, fileSize) }
            }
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

        guard let item, let sender else {
            finish(.failed("internal state missing at finalize"), response: .serverError)
            return
        }
        let itemKey = item.itemKey
        let digest = Self.hex(hasher.finalize())
        guard expectedDigest ?? digest == digest else {
            Self.log.error("checksum mismatch")
            store.remove(offset..<(offset + expectedBytes), from: itemKey, of: sender.deviceID)
            finish(.failed("checksum mismatch"), response: .unprocessable)
            return
        }
        switch store.takeForChecking(itemKey, from: sender.deviceID, arrived: part == nil ? digest : nil) {
        case .no: finish(.storedPart(item, sender), response: .ok)
        case .later: finish(.storedPart(item, sender), response: .accepted)
        case .now(let file): check(file, item, sender, response: .ok)
        }
    }

    /// Pieces were right one by one, but what an interrupted upload left
    /// behind was never checked. Reading it all again takes a while.
    private func check(
        _ file: PartialTransferStore.Unchecked, _ item: IncomingTransferItemInfo, _ sender: TransferHTTPHeaders.Sender,
        response: HTTPResponse
    ) {
        idleTimer?.cancel()
        let isRight = (file.arrivedSHA256Hex ?? (try? Self.digest(of: file.url))) == file.sha256Hex
        guard let result = store.checked(item.itemKey, from: sender.deviceID, isRight: isRight) else {
            finish(.failed(isRight ? "couldn't hand over the item" : "checksum mismatch in the whole file"),
                   response: isRight ? .serverError : .unprocessable)
            return
        }
        Self.log.info("delivered \(item.itemKey, privacy: .public)")
        finish(.delivered(item, sender, result.url), response: response)
    }

    private static func hex(_ digest: SHA256.Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func digest(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let data = try autoreleasepool(invoking: { try handle.read(upToCount: 1 << 20) }), !data.isEmpty {
            hasher.update(data: data)
        }
        return hex(hasher.finalize())
    }

    // MARK: - Finish / response

    private struct HTTPResponse {
        let status: Int
        let reason: String
        var header = ""

        static let ok             = HTTPResponse(status: 200, reason: "OK")
        static let accepted       = HTTPResponse(status: 202, reason: "Accepted")
        static let badRequest     = HTTPResponse(status: 400, reason: "Bad Request")
        static let notFound       = HTTPResponse(status: 404, reason: "Not Found")
        static let forbidden      = HTTPResponse(status: 403, reason: "Forbidden")
        static let conflict       = HTTPResponse(status: 409, reason: "Conflict")
        static let payloadTooLarge = HTTPResponse(status: 413, reason: "Content Too Large")
        static let lengthRequired = HTTPResponse(status: 411, reason: "Length Required")
        static let unprocessable  = HTTPResponse(status: 422, reason: "Unprocessable Content")
        static let hasPart        = HTTPResponse(status: 416, reason: "Range Not Satisfiable")
        static let busy           = HTTPResponse(status: 503, reason: "Service Unavailable")
        static func missing(_ ranges: ByteRangeSet) -> HTTPResponse {
            HTTPResponse(status: 200, reason: "OK", header: "\(TransferHTTPHeaders.missing): \(ranges.text)\r\n")
        }
        static let serverError    = HTTPResponse(status: 500, reason: "Internal Server Error")

        func data(closes: Bool) -> Data {
            Data("HTTP/1.1 \(status) \(reason)\r\n\(header)Content-Length: 0\r\n\(closes ? "Connection: close\r\n" : "")\r\n".utf8)
        }
    }

    private func finish(_ outcome: Outcome, response: HTTPResponse?) {
        guard !finished else { return }
        finished = true
        idleTimer?.cancel()
        idleTimer = nil
        try? fileHandle?.close()
        fileHandle = nil
        claim = nil
        keepPart()
        // First, so that the app has the file by the time the sender says so.
        report(outcome)

        if let response {
            // Closing at once can lose the answer, so the sender gets a moment
            // to read it and close (or, if it was refused, to stop).
            let isEarly = !bodyStarted || receivedBytes < expectedBytes
            // Not when something of the request may still be on its way.
            if isReusable, item == nil ? isQuestion : !isEarly {
                connection.send(response.data(closes: false), isLast: false) {}
                let next = HTTPConnectionHandler(
                    connection: connection, queue: queue, store: store, authorizer: authorizer, room: room,
                    onBodyStart: onBodyStart, onProgress: onProgress, onNext: onNext, onFinish: onFinish)
                next.goOn()
                onNext(next)
                return
            }
            connection.send(response.data(closes: true), isLast: !isEarly) { [self] in
                if isEarly || connection.losesAnswers { linger() } else { connection.cancel() }
            }
        } else {
            connection.cancel()
        }
    }

    private func report(_ outcome: Outcome) {
        if case .failed(let reason) = outcome, bodyStarted, let item {
            onFinish(self, .interrupted(item, reason))
        } else {
            onFinish(self, outcome)
        }
    }

    private func linger() {
        queue.asyncAfter(deadline: .now() + Self.lingerTimeout) { [connection] in connection.cancel() }
        discard()
    }

    private func discard() {
        connection.receive(atMost: Self.chunkSize) { [self] _, isComplete, error in
            if isComplete || error != nil { connection.cancel() } else { discard() }
        }
    }

    private func keepPart() {
        guard bodyStarted, receivedBytes < expectedBytes, let item, let sender else { return }
        store.pause(item.itemKey, from: sender.deviceID)
    }

    /// Ends an upload under way, if it's from this device.
    func cancel(from senderID: UUID) {
        queue.async { [self] in
            if sender?.deviceID == senderID { finish(.failed("its sender may not upload any more"), response: nil) }
        }
    }

    private func resetIdleTimer(_ timeout: TimeInterval = idleTimeout) {
        idleTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + timeout)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            finish(!isFirst && !bodyStarted ? .answered : .failed("idle timeout"), response: nil)
        }
        timer.resume()
        idleTimer = timer
    }
}
