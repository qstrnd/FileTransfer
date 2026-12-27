import Foundation

/// What someone wrote under "Send Feedback", and what's needed to look into it.
public nonisolated struct Feedback: Equatable, Sendable {
    public let message: String
    /// JPEGs, made small by `ScreenshotGate`.
    public let screenshots: [Data]
    /// "1.0 (26)"
    public let appVersion: String
    /// "iPhone, iOS 26.1"
    public let system: String

    public init(message: String, screenshots: [Data] = [], appVersion: String, system: String) {
        self.message = message
        self.screenshots = screenshots
        self.appVersion = appVersion
        self.system = system
    }
}

public nonisolated enum FeedbackError: Error, Equatable {
    /// The connection failed, or the service broke.
    case notDelivered
    /// This app sent feedback less than a day ago. Only the service knows for
    /// how much longer: the device's date can be changed.
    case tooSoon(wait: TimeInterval)
    /// The service takes no more feedback today.
    case full
}

/// Delivers feedback to the developer.
@MainActor
public protocol FeedbackGate {
    /// - Returns: How long to wait before sending more.
    func send(_ feedback: Feedback) async throws(FeedbackError) -> TimeInterval
}

/// Makes a picture small enough to send. Nil when it isn't one.
@MainActor
public protocol ScreenshotGate {
    func prepared(_ picture: Data) async -> Data?
}
