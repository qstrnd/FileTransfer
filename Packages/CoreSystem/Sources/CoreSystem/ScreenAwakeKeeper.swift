import UIKit

/// Keeps the screen lit while anything needs the app to stay open: a locked
/// device suspends it.
@MainActor
public final class ScreenAwakeKeeper {
    /// Who needs the screen on. The app names its own.
    public struct Reason: Hashable, Sendable {
        let name: String
        public nonisolated init(_ name: String) { self.name = name }
    }

    public static let shared = ScreenAwakeKeeper()

    private var reasons: Set<Reason> = []

    public func keepAwake(_ isNeeded: Bool, for reason: Reason) {
        if isNeeded { reasons.insert(reason) } else { reasons.remove(reason) }
        UIApplication.shared.isIdleTimerDisabled = !reasons.isEmpty
    }
}
