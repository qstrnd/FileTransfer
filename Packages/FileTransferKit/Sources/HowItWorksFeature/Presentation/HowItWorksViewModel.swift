import CoreSystemInterfaces
import Domain
import Foundation
import Observation

/// One screen of "How It Works": a chapter of the story, or the permissions
/// that follow it.
public nonisolated enum HowItWorksPage: Hashable, Sendable {
    case story(StoryStep)
    case permissions

    public static let all = StoryStep.allCases.map(Self.story) + [.permissions]
    public var index: Int { Self.all.firstIndex(of: self) ?? 0 }
}

/// Drives the "How It Works" story: which chapter plays, and what the buttons do.
@Observable
public final class HowItWorksViewModel {
    /// Reopened from the ⋯ menu, rather than shown on first launch.
    public let isReplay: Bool
    /// Without the story: "Permissions" in the ⋯ menu.
    public let permissionsOnly: Bool
    public let permissions: PermissionsViewModel
    public private(set) var playback: StoryPlayback
    private(set) var isAtPermissions: Bool

    private let onStoryTold: () -> Void
    private let onFinish: () -> Void
    private let now: () -> Date
    private let usage: (any UsageGate)?
    /// How the story ended the first time. Counted when the person leaves:
    /// before that they haven't had the chance to turn counting off.
    private var storyEnd: UsageEvent?

    /// - Parameter onStoryTold: The story is over and the permissions show.
    ///   Changing a permission in Settings makes the system quit the app, and
    ///   the story shouldn't start over after that.
    public init(
        isReplay: Bool = false,
        permissionsOnly: Bool = false,
        start: HowItWorksPage = .story(.find),
        permissions: PermissionsViewModel,
        usage: (any UsageGate)? = nil,
        now: @escaping () -> Date = { Date() },
        onStoryTold: @escaping () -> Void = {},
        onFinish: @escaping () -> Void
    ) {
        self.isReplay = isReplay
        self.permissionsOnly = permissionsOnly
        self.permissions = permissions
        self.usage = usage
        self.now = now
        self.onStoryTold = onStoryTold
        self.onFinish = onFinish
        switch permissionsOnly ? .permissions : start {
        case .story(let step):
            playback = StoryPlayback(step: step, now: now())
            isAtPermissions = false
        case .permissions:
            playback = StoryPlayback(step: .browser, now: now())
            isAtPermissions = true
        }
    }

    public var step: StoryStep { playback.step }
    public var page: HowItWorksPage { isAtPermissions ? .permissions : .story(step) }
    /// The main button leaves, because there's nothing left to show or ask.
    public var isDone: Bool { isAtPermissions && permissions.next == nil && !permissions.isAsking }

    /// The main button: the next page, the next system question, or out.
    public func proceed() async {
        guard isAtPermissions else { return showNext() }
        if isDone { finish() } else { await permissions.askNext() }
    }

    /// A swipe forward; never leaves or asks anything by accident.
    func showNext() {
        if !isAtPermissions, !playback.advance(now: now()) { showPermissions() }
    }

    func showPrevious() {
        guard !permissionsOnly else { return }
        if isAtPermissions { isAtPermissions = false } else { _ = playback.goBack(now: now()) }
    }

    /// On first launch the questions come anyway, so they stay explained.
    func skip() {
        if isReplay { finish() } else { showPermissions(skippedAt: String(describing: step)) }
    }

    private func showPermissions(skippedAt chapter: String? = nil) {
        if storyEnd == nil { storyEnd = .storyEnded(skippedAt: chapter) }
        isAtPermissions = true
        onStoryTold()
    }

    private func finish() {
        if !isReplay {
            if let storyEnd { usage?.count(storyEnd) }
            switch permissions.localNetwork {
            case .on: usage?.count(.networkChecked(isReachable: true))
            case .off: usage?.count(.networkChecked(isReachable: false))
            default: break
            }
        }
        permissions.stop()
        onFinish()
    }
}
