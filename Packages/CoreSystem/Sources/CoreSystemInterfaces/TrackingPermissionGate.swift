import Foundation

/// What the user answered to one of the system's permission questions.
public nonisolated enum PermissionAnswer: Equatable, Sendable {
    case notAsked
    /// The question is on screen, or the answer is being looked up.
    case asking
    case on
    case off
    /// Decided, in more than an on or off, and may be changed right here.
    case canChange
}

/// The system's question about tracking for ads. iOS shows it once ever;
/// later changes are made in Settings.
@MainActor
public protocol TrackingPermissionGate: AnyObject {
    var answer: PermissionAnswer { get }
    func ask() async -> PermissionAnswer
}
