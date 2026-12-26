import Domain
import Foundation

/// The ad network's own consent form. Never contacted for people who bought
/// Remove Ads.
@MainActor
public protocol AdConsentGate: AnyObject {
    var status: AdConsentStatus { get }
    /// False once someone refused personalized ads in the form: asking about
    /// tracking would be the same question again.
    var allowsTrackingQuestion: Bool { get }
    /// Asks the network whether consent is needed here.
    func refresh() async
    /// Shows the form, the first time or to change the answer.
    func ask() async
}
