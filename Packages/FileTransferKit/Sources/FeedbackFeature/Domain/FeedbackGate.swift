import Foundation

/// What someone wrote under "Send Feedback", and what's needed to look into it.
public nonisolated struct Feedback: Equatable, Sendable {
    public let message: String
    /// "1.0 (26)"
    public let appVersion: String
    /// "iPhone, iOS 26.1"
    public let system: String

    public init(message: String, appVersion: String, system: String) {
        self.message = message
        self.appVersion = appVersion
        self.system = system
    }
}

/// The connection failed, or the service refused.
public nonisolated enum FeedbackError: Error {
    case notDelivered
}

/// Delivers feedback to the developer. Throws when it couldn't.
@MainActor
public protocol FeedbackGate {
    func send(_ feedback: Feedback) async throws
}
