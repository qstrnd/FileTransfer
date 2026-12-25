import Foundation

/// What someone wrote under "Send Feedback", and what's needed to look into it.
nonisolated struct Feedback: Equatable, Sendable {
    let message: String
    /// "1.0 (26)"
    let appVersion: String
    /// "iPhone, iOS 26.1"
    let system: String
}

/// Delivers feedback to the developer. Throws when it couldn't.
@MainActor
protocol FeedbackGate {
    func send(_ feedback: Feedback) async throws
}
