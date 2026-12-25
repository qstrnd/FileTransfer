import Foundation

/// One file upload to a peer's transfer server.
nonisolated struct FileUploadRequest: Sendable {
    let endpoint: PeerEndpoint
    /// Fingerprint of the key the server has to prove before anything is sent.
    let serverKey: String
    let fileURL: URL
    /// Complete X-FT-* set built by `TransferHTTPHeaders.encode`.
    let headers: [String: String]
    /// `"<transferID>/<index>/<kind>"`, with `"@<start>"` after it for a piece.
    /// Stable across retries; also used as the URLSession task description so
    /// completions can be matched after an app relaunch.
    let itemKey: String
    let expectedBytes: Int64
}

/// Terminal outcome of a single upload attempt (not of the item — the send
/// coordinator decides whether to retry, fall back, or fail).
nonisolated enum FileUploadOutcome: Sendable, Equatable {
    /// 200 (stored) or 409 (already stored — a retry after a lost response).
    case delivered
    /// Any other HTTP status.
    case rejected(status: Int)
    /// Connection-level failure: refused, reset, timeout, unreachable.
    case transport(String)
    case cancelled
}

/// What a receiver says it still needs of a file.
nonisolated enum MissingBytesAnswer: Sendable, Equatable {
    case complete
    case missing(ByteRangeSet)
    /// An older version, which only takes whole files.
    case unsupported
    case failed(FileUploadOutcome)
}

@MainActor
protocol FileUploadGate: AnyObject {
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
    func missingBytes(of request: FileUploadRequest) async -> MissingBytesAnswer { .unsupported }
}

@MainActor
protocol FileUploadEvents: AnyObject {
    func uploadProgressed(itemKey: String, sentBytes: Int64, totalBytes: Int64)
    func uploadFinished(itemKey: String, outcome: FileUploadOutcome)
    /// The system woke the app because uploads ended while it was suspended.
    func wokenForUploads()
}

extension FileUploadEvents {
    func wokenForUploads() {}
}
