import Foundation

/// What's written but not sent yet, and when sending works again.
public nonisolated struct FeedbackDraft: Equatable, Sendable {
    public static let screenshotLimit = 5
    /// How long the service asks to wait between two messages.
    public static let pause: TimeInterval = 24 * 60 * 60

    public var message: String
    public var screenshots: [Data]
    public var sendsAgainAt: Date?

    public init(message: String = "", screenshots: [Data] = [], sendsAgainAt: Date? = nil) {
        self.message = message
        self.screenshots = screenshots
        self.sendsAgainAt = sendsAgainAt
    }

    /// Nil when nothing has to wait. Never more than a day, so a date that was
    /// set back for a while can't lock the form for longer.
    public func wait(at now: Date) -> TimeInterval? {
        guard let sendsAgainAt, sendsAgainAt > now else { return nil }
        return min(sendsAgainAt.timeIntervalSince(now), Self.pause)
    }
}

/// Keeps the draft while the form is closed.
@MainActor
public protocol FeedbackDraftStore {
    func load() -> FeedbackDraft
    func save(_ draft: FeedbackDraft)
}
