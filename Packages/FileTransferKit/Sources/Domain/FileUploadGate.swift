import CoreUtilities
import Foundation

/// One file upload to a peer's transfer server.
public nonisolated struct FileUploadRequest: Sendable {
    /// Nil to upload over the connection to the peer.
    public let endpoint: PeerEndpoint?
    /// Fingerprint of the key the server has to prove before anything is sent.
    public let serverKey: String
    public let fileURL: URL
    /// Complete X-FT-* set built by `TransferHTTPHeaders.encode`.
    public let headers: [String: String]
    /// `"<transferID>/<index>/<kind>"`, with `"@<start>"` after it for a piece.
    /// Stable across retries; also used as the URLSession task description so
    /// completions can be matched after an app relaunch.
    public let itemKey: String
    public let expectedBytes: Int64

    public init(
        endpoint: PeerEndpoint?,
        serverKey: String,
        fileURL: URL,
        headers: [String: String],
        itemKey: String,
        expectedBytes: Int64
    ) {
        self.endpoint = endpoint
        self.serverKey = serverKey
        self.fileURL = fileURL
        self.headers = headers
        self.itemKey = itemKey
        self.expectedBytes = expectedBytes
    }
}

/// Terminal outcome of a single upload attempt (not of the item — the send
/// coordinator decides whether to retry, fall back, or fail).
public nonisolated enum FileUploadOutcome: Sendable, Equatable {
    /// 200 (stored) or 409 (already stored — a retry after a lost response).
    case delivered
    /// 202: all of it is there. It counts once the checksum follows.
    case awaitingChecksum
    /// Any other HTTP status.
    case rejected(status: Int)
    /// Connection-level failure: refused, reset, timeout, unreachable.
    case transport(String)
    case cancelled

    /// What the receiver's answer means.
    public init(status: Int) {
        self = switch status {
        case 200, 409: .delivered // 409 = already stored (retry after lost response)
        case 202: .awaitingChecksum
        default: .rejected(status: status)
        }
    }
}

/// What a receiver says it still needs of a file.
public nonisolated enum MissingBytesAnswer: Sendable, Equatable {
    case complete
    case missing(ByteRangeSet)
    /// An older version, which only takes whole files.
    case unsupported
    case failed(FileUploadOutcome)

    /// - Parameter missing: the `TransferHTTPHeaders.missing` of the answer.
    public init(status: Int, missing: String?, size: Int64) {
        switch status {
        case 200:
            guard let missing else { self = .unsupported; return }
            self = ByteRangeSet(text: missing, size: size).map(Self.missing) ?? .failed(.transport("the answer makes no sense"))
        case 409: self = .complete
        case 404: self = .unsupported
        default: self = .failed(.rejected(status: status))
        }
    }
}

@MainActor
public protocol FileUploadGate: AnyObject {
    var events: (any FileUploadEvents)? { get set }
    /// Starts the upload and returns a Progress tracking bytes sent for this
    /// attempt. The coordinator owns per-item Progress; this one is per-attempt.
    @discardableResult
    func upload(_ request: FileUploadRequest) -> Progress
    /// Cancels all in-flight uploads whose itemKey starts with `transferID`.
    func cancelUploads(withPrefix transferID: String)
    /// Asks the receiver how much of the file it has. Uses everything of the
    /// request but the file.
    func missingBytes(of request: FileUploadRequest) async -> MissingBytesAnswer
}

extension FileUploadGate {
    public func missingBytes(of request: FileUploadRequest) async -> MissingBytesAnswer { .unsupported }
}

@MainActor
public protocol FileUploadEvents: AnyObject {
    func uploadProgressed(itemKey: String, sentBytes: Int64, totalBytes: Int64)
    func uploadFinished(itemKey: String, outcome: FileUploadOutcome)
    /// The system woke the app because uploads ended while it was suspended.
    func wokenForUploads()
}

extension FileUploadEvents {
    public func wokenForUploads() {}
}
