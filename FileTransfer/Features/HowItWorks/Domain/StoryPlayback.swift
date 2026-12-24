import Foundation

/// Which chapter plays and since when. Pure: the clock is always passed in,
/// so the same instant gives the same frame.
///
/// A chapter plays once, rests on its last frame, then plays again. Moving on
/// early runs the rest of the scene quickly instead of cutting it off.
nonisolated struct StoryPlayback: Equatable, Sendable {
    struct Frame: Equatable, Sendable {
        /// Seconds on the story's timeline.
        var time: Double
        /// Below 1 only around a cut, where the scene fades out and in.
        var opacity: Double
    }

    private(set) var step: StoryStep
    /// When the current chapter was asked for.
    private var began: Date
    /// Where on the timeline the scene was then; equal to the chapter's start
    /// unless the previous one was still playing.
    private var from: Double
    /// Fades in at the start: the scene cut here from somewhere else.
    private var startsWithCut = false

    static let rest = 3.0
    static let fade = 0.3
    static let longestCatchUp = 0.7

    init(step: StoryStep = .find, now: Date) {
        self.step = step
        began = now
        from = step.start
    }

    /// Moves on to the next chapter; the words change at once and the scene
    /// catches up. False on the last chapter.
    mutating func advance(now: Date) -> Bool {
        guard let next = step.next else { return false }
        from = min(frame(at: now).time, next.start)
        step = next
        began = now
        startsWithCut = false
        return true
    }

    /// Back to the chapter before, from its beginning.
    mutating func goBack(now: Date) -> Bool {
        guard let previous = step.previous else { return false }
        self = StoryPlayback(step: previous, now: now)
        startsWithCut = true
        return true
    }

    /// Seconds spent running through what is left of the previous chapter.
    private var catchUp: Double { min((step.start - from) / 7, Self.longestCatchUp) }

    func frame(at now: Date) -> Frame {
        var elapsed = max(0, now.timeIntervalSince(began))
        if elapsed < catchUp {
            return Frame(time: from + (step.start - from) * elapsed / catchUp, opacity: 1)
        }
        elapsed -= catchUp
        let length = step.end - step.start
        let cycle = length + Self.rest
        let position = elapsed.truncatingRemainder(dividingBy: cycle)
        let fadesIn = startsWithCut || elapsed >= cycle
        let fadeIn = fadesIn ? min(1, position / Self.fade) : 1
        let fadeOut = min(1, (cycle - position) / Self.fade)
        return Frame(time: step.start + min(position, length), opacity: min(fadeIn, fadeOut))
    }
}
