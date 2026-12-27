import Foundation

/// Terminal failure for a single outgoing transfer item, after all transports
/// and retries have been exhausted. Carried to the UI through the
/// `onItemCompleted` closure of `sendMedia`/`sendFiles` so failures are
/// reported honestly instead of being silently logged.
public nonisolated enum TransferSendError: Error, Sendable, Equatable {
    /// No route to the peer: no upload server found and not connected.
    case peerUnreachable
    /// TCP/connection-level failure talking to the peer's server.
    case connectionFailed(String)
    /// The peer's server rejected the upload with a non-retryable HTTP status.
    case serverRejected(status: Int)
    /// The uploaded bytes did not match the declared SHA-256 after retries.
    case checksumMismatch
    case timedOut
    case cancelled
    /// Sending over the connection to the peer failed.
    case directFailed(String)
    /// The source file disappeared before it could be read/uploaded.
    case sourceFileMissing
    /// Not enough room on this device to pack a folder.
    case noRoomToPack
}

nonisolated extension TransferSendError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .peerUnreachable:            String(localized: "Device is unreachable")
        case .connectionFailed:           String(localized: "Connection to the device failed")
        case .serverRejected(let status): String(localized: "Device rejected the transfer (\(status))")
        case .checksumMismatch:           String(localized: "Transfer arrived corrupted")
        case .timedOut:                   String(localized: "Transfer timed out")
        case .cancelled:                  String(localized: "Transfer cancelled")
        case .directFailed:            String(localized: "Nearby connection failed")
        case .sourceFileMissing:          String(localized: "File is no longer available")
        case .noRoomToPack:               String(localized: "Not enough space on this device to pack the folder")
        }
    }
}
