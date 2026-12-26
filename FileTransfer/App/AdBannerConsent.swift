import AdsFeature
import Domain
import Foundation
import HowItWorksFeature

/// Lets the permissions screen show the ad network's consent form. The banner
/// has to know about a new answer, so it goes through its view model.
final class AdBannerConsent: AdConsentGate {
    private let banner: AdBannerViewModel
    init(banner: AdBannerViewModel) { self.banner = banner }

    var status: AdConsentStatus { banner.consent }
    var allowsTrackingQuestion: Bool { banner.allowsTrackingQuestion }
    func refresh() async { await banner.refreshConsent() }
    func ask() async { await banner.askForConsent() }
}
