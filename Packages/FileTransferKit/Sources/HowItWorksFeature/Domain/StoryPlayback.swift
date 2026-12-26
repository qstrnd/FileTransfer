import Foundation

/// Which chapter plays and since when. Pure: the clock is always passed in,
/// so the same instant gives the same frame.
///
/// A chapter plays once, rests on its last frame, then plays again. Moving to
/// another one fades the scene out where it is and in at the new beginning.
public nonisolated struct StoryPlayback: Equatable, Sendable {
    public struct Frame: Equatable, Sendable {
        /// Seconds on the story's timeline.
        var time: Double
        /// Below 1 only around a cut, where the scene fades out and in.
        public var opacity: Double

        public init(time: Double, opacity: Double) {
            self.time = time
            self.opacity = opacity
        }
    }

    public private(set) var step: StoryStep
    /// When the current chapter was asked for.
    private var began: Date
    /// What showed then, which fades out first; nil for the first chapter.
    private var leaving: Frame?

    public static let rest = 3.0
    public static let fade = 0.3

    public init(step: StoryStep = .find, now: Date) {
        self.step = step
        began = now
    }

    /// Moves on to the next chapter. False on the last one.
    mutating func advance(now: Date) -> Bool { move(to: step.next, now: now) }

    /// Back to the chapter before, from its beginning. False on the first one.
    public mutating func goBack(now: Date) -> Bool { move(to: step.previous, now: now) }

    private mutating func move(to other: StoryStep?, now: Date) -> Bool {
        guard let other else { return false }
        leaving = frame(at: now)
        step = other
        began = now
        return true
    }

    public func frame(at now: Date) -> Frame {
        var elapsed = max(0, now.timeIntervalSince(began))
        if let leaving {
            // Shorter for a scene that was only just fading in.
            let fadeOut = leaving.opacity * Self.fade
            if elapsed < fadeOut {
                return Frame(time: leaving.time, opacity: leaving.opacity - elapsed / Self.fade)
            }
            elapsed -= fadeOut
        }
        let length = step.end - step.start
        let cycle = length + Self.rest
        let position = elapsed.truncatingRemainder(dividingBy: cycle)
        let fadesIn = leaving != nil || elapsed >= cycle
        let fadeIn = fadesIn ? min(1, position / Self.fade) : 1
        let fadeOut = min(1, (cycle - position) / Self.fade)
        return Frame(time: step.start + min(position, length), opacity: min(fadeIn, fadeOut))
    }
}
