import UIKit

/// Keeps the screen lit while anything needs the app to stay open: a locked
/// device suspends it.
@MainActor
final class ScreenAwakeKeeper {
    enum Reason { case transfer, connection, browserPage }

    static let shared = ScreenAwakeKeeper()

    private var reasons: Set<Reason> = []

    func keepAwake(_ isNeeded: Bool, for reason: Reason) {
        if isNeeded { reasons.insert(reason) } else { reasons.remove(reason) }
        UIApplication.shared.isIdleTimerDisabled = !reasons.isEmpty
    }
}
