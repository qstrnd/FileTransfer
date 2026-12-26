import Domain
import Foundation

/// An ad to draw in the banner slot. The words and icon come from the ad
/// network; `id` finds the network's own object again when it's drawn.
public nonisolated struct NativeAdContent: Equatable, Identifiable, Sendable {
    public let id: UUID
    public let headline: String
    public let callToAction: String?
    public let icon: Data?

    public init(id: UUID, headline: String, callToAction: String?, icon: Data?) {
        self.id = id
        self.headline = headline
        self.callToAction = callToAction
        self.icon = icon
    }
}

/// The ad network. Nothing is asked of it for people who bought Remove Ads.
@MainActor
public protocol AdGate: AnyObject {
    /// Asks for consent where the law requires it, then starts the network.
    /// False when no ads may be requested.
    func prepare() async -> Bool
    /// Nil when there's no ad to show, or no internet.
    func loadAd() async -> NativeAdContent?
    var consent: AdConsentStatus { get }
    /// See `AdTrackingPolicy`.
    var allowsTrackingQuestion: Bool { get }
    /// Asks the network whether consent is needed where the user is.
    func refreshConsent() async
    /// Shows the consent form, the first time or to change the answer.
    func askForConsent() async
}
