import StoreKit
import UIKit

/// Apple's rating prompt. It always appears in builds run from Xcode, never in
/// TestFlight, and in App Store builds when iOS thinks it's fine.
public struct AppStoreRatingPrompt: RatingPromptGate {
    public init() {}

    public func ask() {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
        if let scene { AppStore.requestReview(in: scene) }
    }
}
