import Foundation

/// What the user answered to one of the system's permission questions.
nonisolated enum PermissionAnswer: Equatable, Sendable {
    case notAsked
    /// The question is on screen, or the answer is being looked up.
    case asking
    case on
    case off
}

/// The system's question about tracking for ads. iOS shows it once ever;
/// later changes are made in Settings.
@MainActor
protocol TrackingPermissionGate: AnyObject {
    var answer: PermissionAnswer { get }
    func ask() async -> PermissionAnswer
}
