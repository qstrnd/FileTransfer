import Foundation

/// How much of a file has arrived at the other device.
///
/// What the system reports as sent can run many megabytes ahead of what has
/// arrived: a few photos count as sent at once. So the receiver says how much
/// it has. What was sent counts only while the receiver is quiet, which it is
/// when either app is in the background.
public nonisolated struct DeliveryProgress {
    static let quietAfter: Duration = .seconds(1)

    private var lastHeard: ContinuousClock.Instant

    public init(now: ContinuousClock.Instant = .now) { lastHeard = now }

    /// The bytes to show after sending more, or nil to leave it as it is.
    public func sent(_ bytes: Int64, now: ContinuousClock.Instant = .now) -> Int64? {
        lastHeard.duration(to: now) > Self.quietAfter ? bytes : nil
    }

    /// The bytes to show once the receiver says it has this many of `total`.
    public mutating func received(_ bytes: Int64, of total: Int64, now: ContinuousClock.Instant = .now) -> Int64 {
        lastHeard = now
        return min(max(0, bytes), total)
    }
}

/// Lets a report through at most every `interval`.
public nonisolated struct ReportPace {
    static let interval: Duration = .milliseconds(100)

    public init() {}

    private var last: ContinuousClock.Instant?

    public mutating func isDue(now: ContinuousClock.Instant = .now) -> Bool {
        if let last, last.duration(to: now) < Self.interval { return false }
        last = now
        return true
    }
}
