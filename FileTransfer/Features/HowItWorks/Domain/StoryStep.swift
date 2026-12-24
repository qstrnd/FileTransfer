import Foundation

/// The four chapters of the "How It Works" story. They share one timeline:
/// each starts where the one before ends, so the scene never jumps when the
/// story moves on.
nonisolated enum StoryStep: Int, CaseIterable, Sendable {
    /// Two devices find each other.
    case find
    /// One asks to connect, the other accepts.
    case connect
    /// A photo, a file and a message fly across.
    case send
    /// An Android phone and a PC join from a web browser.
    case browser

    /// Seconds on the story's timeline.
    var start: Double {
        switch self {
        case .find: 0
        case .connect: 4.6
        case .send: 10.4
        case .browser: 18.4
        }
    }

    var end: Double { next?.start ?? 29.9 }

    /// The moment that tells the chapter best in a single picture, for Reduce
    /// Motion and snapshots.
    var still: Double {
        switch self {
        case .find: 4.55
        case .connect: 7.7
        case .send: 18.2
        case .browser: 29.8
        }
    }

    var next: StoryStep? { StoryStep(rawValue: rawValue + 1) }
    var previous: StoryStep? { StoryStep(rawValue: rawValue - 1) }
}
