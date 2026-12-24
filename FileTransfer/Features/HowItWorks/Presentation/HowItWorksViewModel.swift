import Foundation
import Observation

/// Drives the "How It Works" story: which chapter plays, and what the buttons do.
@Observable
final class HowItWorksViewModel {
    /// Reopened from the ⋯ menu, rather than shown on first launch.
    let isReplay: Bool
    private(set) var playback: StoryPlayback

    private let onFinish: () -> Void
    private let now: () -> Date

    init(
        isReplay: Bool = false,
        start: StoryStep = .find,
        now: @escaping () -> Date = { Date() },
        onFinish: @escaping () -> Void
    ) {
        self.isReplay = isReplay
        self.now = now
        self.onFinish = onFinish
        playback = StoryPlayback(step: start, now: now())
    }

    var step: StoryStep { playback.step }
    var isLastStep: Bool { step.next == nil }

    /// The main button: the next chapter, or out of the story.
    func proceed() {
        if !playback.advance(now: now()) { onFinish() }
    }

    /// A swipe forward; never leaves the story by accident.
    func showNext() { _ = playback.advance(now: now()) }
    func showPrevious() { _ = playback.goBack(now: now()) }
    func skip() { onFinish() }
}
