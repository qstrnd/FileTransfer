import Foundation

/// Asks for an App Store rating after something went well, once
/// `RatingPolicy` says it's time and nothing else has been on screen for two
/// seconds.
@MainActor
public final class AskForRatingUseCase {
    /// Checks in a row, half a second apart, that must find a quiet screen.
    public static let quietChecks = 4
    /// Gives up after a minute: later, the prompt would no longer follow the
    /// transfer but interrupt something else. The next success tries again.
    static let maximumChecks = 120

    private let store: any RatingHistoryStore
    private let prompt: any RatingPromptGate
    private let version: String
    private let calendar: Calendar
    private let now: () -> Date
    private let pause: () async -> Void
    public private(set) var waiting: Task<Void, Never>?

    public init(
        store: any RatingHistoryStore,
        prompt: any RatingPromptGate,
        version: String,
        calendar: Calendar = .current,
        now: @escaping () -> Date = { .now },
        pause: @escaping () async -> Void = { try? await Task.sleep(for: .milliseconds(500)) }
    ) {
        self.store = store
        self.prompt = prompt
        self.version = version
        self.calendar = calendar
        self.now = now
        self.pause = pause
        // The week of use starts now, not with the first success.
        if store.history == nil { store.history = RatingHistory(firstUse: now()) }
    }

    /// - Parameter isQuiet: Whether nothing is on, over or on its way to the screen.
    public func succeeded(isQuiet: @escaping () -> Bool) {
        update { $0.recordSuccess(at: now(), calendar: calendar) }
        guard isDue else { return }
        waiting?.cancel()
        waiting = Task { await askWhenQuiet(isQuiet) }
    }

    public func failed() {
        waiting?.cancel()
        update { $0.recordProblem(at: now()) }
    }

    private func askWhenQuiet(_ isQuiet: () -> Bool) async {
        var quiet = 0
        for _ in 0..<Self.maximumChecks {
            await pause()
            guard !Task.isCancelled else { return }
            quiet = isQuiet() ? quiet + 1 : 0
            guard quiet >= Self.quietChecks else { continue }
            guard isDue else { return }
            update { $0.recordRequest(at: now(), version: version) }
            prompt.ask()
            return
        }
    }

    private var isDue: Bool {
        guard let history = store.history else { return false }
        return RatingPolicy.isDue(history, now: now(), version: version, calendar: calendar)
    }

    private func update(_ change: (inout RatingHistory) -> Void) {
        var history = store.history ?? RatingHistory(firstUse: now())
        change(&history)
        store.history = history
    }
}
