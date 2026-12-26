import Foundation

/// Keeps `RatingHistory` across launches.
@MainActor
public protocol RatingHistoryStore: AnyObject {
    /// Nil before the first save.
    var history: RatingHistory? { get set }
}

/// The system's rating prompt. The system decides whether it really appears,
/// and doesn't say.
@MainActor
public protocol RatingPromptGate {
    func ask()
}
