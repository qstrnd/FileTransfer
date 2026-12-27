import Foundation

/// What the send coordinator should do after a failed upload attempt.
public nonisolated enum RetryDecision: Sendable, Equatable {
    case retry(after: Duration)
    case changeRoute
    case fail
}

/// Pure decision table for upload retries.
///
/// Retryable outcomes — transport errors, 5xx, and 422 (bytes corrupted in
/// transit; a re-read + re-send usually heals) — get exponential backoff up
/// to `maxAttempts`, then the other way to the device is tried. 413 means it doesn't
/// fit on the other device. Other 4xx statuses mean the two
/// ends disagree about the protocol; retrying the same bytes can't help, so
/// the other way is tried immediately. A cancelled upload is retried too: the system does
/// that when the user swipes the app away. Uploads the app itself stops never
/// get here.
public nonisolated struct TransferRetryPolicy: Sendable {
    var maxAttempts = 3
    var baseDelay: Duration = .seconds(1)
    public var maxDelay: Duration = .seconds(8)

    public init(maxAttempts: Int = 3, baseDelay: Duration = .seconds(1), maxDelay: Duration = .seconds(8)) {
        self.maxAttempts = maxAttempts
        self.baseDelay = baseDelay
        self.maxDelay = maxDelay
    }

    /// - Parameter attempt: 1-based number of the attempt that just failed.
    public func decision(outcome: FileUploadOutcome, attempt: Int) -> RetryDecision {
        switch outcome {
        case .delivered, .awaitingChecksum:
            return .fail // Not a failure; callers never ask. Defensive default.
        case .rejected(let status) where status == 422 || (500...599).contains(status):
            return retryOrFallback(attempt: attempt)
        case .rejected(status: 413):
            return .fail // No room for it, whichever way it comes.
        case .rejected:
            return .changeRoute
        case .transport, .cancelled:
            return retryOrFallback(attempt: attempt)
        }
    }

    private func retryOrFallback(attempt: Int) -> RetryDecision {
        guard attempt < maxAttempts else { return .changeRoute }
        let exponent = max(0, attempt - 1)
        let delay = baseDelay * (1 << exponent)
        return .retry(after: min(delay, maxDelay))
    }
}
