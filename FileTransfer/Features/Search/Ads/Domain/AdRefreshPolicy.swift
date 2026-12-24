import Foundation

/// When to ask for an ad. Google advises against retrying at once after a
/// failure, and an ad may be shown for an hour at most.
nonisolated enum AdRefreshPolicy {
    /// How often the screen checks whether an ad is due.
    static let checkInterval: Duration = .seconds(60)
    /// Slow on purpose: a banner that keeps changing pulls the eye.
    static let adLifetime: TimeInterval = 5 * 60
    static let retryDelay: TimeInterval = 60

    static func needsAd(hasAd: Bool, lastAttempt: Date?, now: Date) -> Bool {
        guard let lastAttempt else { return true }
        let elapsed = now.timeIntervalSince(lastAttempt)
        // The clock was set back.
        guard elapsed >= 0 else { return true }
        return elapsed >= (hasAd ? adLifetime : retryDelay)
    }
}
