import CoreSystemInterfaces
import UIKit

/// UIKit-backed haptic feedback. Each call creates a fresh generator since
/// these are infrequent, unpredictable events (a tap, an arrival, a failure)
/// rather than a rapid-fire sequence that would benefit from a shared,
/// pre-`prepare()`d instance.
@MainActor
public final class HapticFeedbackService: HapticsGate {
    public static let shared = HapticFeedbackService()

    private init() {}

    public func light() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    public func heavy() {
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
    }

    public func success() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    public func warning() {
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
    }
}
