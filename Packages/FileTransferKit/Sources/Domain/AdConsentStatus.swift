import Foundation

/// Whether the ad network needs the user's consent. The network decides that
/// by where the user is, not the app.
public nonisolated enum AdConsentStatus: Equatable, Sendable {
    /// No law asks for it here, or it isn't known yet.
    case notNeeded
    case notAsked
    /// Answered, or decided by default, and may be changed.
    case canChange
}
