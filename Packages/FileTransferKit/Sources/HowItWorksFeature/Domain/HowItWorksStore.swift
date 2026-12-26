import Foundation

/// Remembers whether the "How It Works" story was already shown, so quitting
/// between the story and the profile screen doesn't start it over.
public protocol HowItWorksStore {
    var hasSeenStory: Bool { get }
    func markStorySeen()
}
