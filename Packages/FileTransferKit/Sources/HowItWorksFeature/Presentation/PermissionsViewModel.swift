import CoreSystemInterfaces
import Domain
import Foundation
import Observation

/// The story's last step: what the system is about to ask, why, and what the
/// user answered. One button asks the questions one after the other.
@Observable
public final class PermissionsViewModel {
    public enum Permission: CaseIterable, Sendable {
        case localNetwork, tracking, adConsent
    }

    public private(set) var localNetwork: PermissionAnswer
    public private(set) var tracking: PermissionAnswer
    /// Nil where the ad network needs no consent.
    public private(set) var adConsent: PermissionAnswer?
    /// Whether how the app is used is counted. Nil where nothing is.
    public var sharesUsage: Bool? {
        didSet { if let sharesUsage { usage?.isOn = sharesUsage } }
    }

    private let networkGate: any LocalNetworkAccessGate
    private let trackingGate: (any TrackingPermissionGate)?
    private let consentGate: (any AdConsentGate)?
    private let hasAds: () -> Bool
    private let usage: (any UsageGate)?
    /// False while a system question covers the app.
    private var isActive = true

    /// - Parameters:
    ///   - trackingGate: Nil where there are no ads (Mac).
    ///   - consentGate: Likewise.
    ///   - hasAds: False for people who bought Remove Ads: they aren't asked.
    ///   - usage: Nil where nothing is counted: there's no switch then.
    ///   - wasNetworkAsked: The system has already asked about the local
    ///     network, so looking the answer up can't bring up its question.
    public init(
        networkGate: any LocalNetworkAccessGate,
        trackingGate: (any TrackingPermissionGate)?,
        consentGate: (any AdConsentGate)? = nil,
        hasAds: @escaping () -> Bool,
        usage: (any UsageGate)? = nil,
        wasNetworkAsked: Bool
    ) {
        self.networkGate = networkGate
        self.trackingGate = trackingGate
        self.consentGate = consentGate
        self.hasAds = hasAds
        self.usage = usage
        sharesUsage = usage?.isOn
        localNetwork = .notAsked
        tracking = trackingGate?.answer ?? .notAsked
        if wasNetworkAsked { askAboutLocalNetwork() }
    }

    public var permissions: [Permission] {
        guard hasAds() else { return [.localNetwork] }
        var shown: [Permission] = [.localNetwork]
        if trackingGate != nil, asksForTracking { shown.append(.tracking) }
        // Last, since only some countries have it.
        if adConsent != nil { shown.append(.adConsent) }
        return shown
    }

    /// The card that says there is an ad.
    var firstAboutAds: Permission? { permissions.first { $0 != .localNetwork } }

    /// Someone who refused personalized ads in the consent form isn't asked
    /// the same again.
    private var asksForTracking: Bool {
        guard tracking == .notAsked, adConsent == .canChange, let consentGate else { return true }
        return consentGate.allowsTrackingQuestion
    }

    public func answer(_ permission: Permission) -> PermissionAnswer {
        switch permission {
        case .localNetwork: localNetwork
        case .adConsent: adConsent ?? .canChange
        case .tracking: tracking
        }
    }

    /// The one the button asks about next; nil once all are answered.
    public var next: Permission? { permissions.first { answer($0) == .notAsked } }
    var isAsking: Bool { permissions.contains { answer($0) == .asking } }

    public func askNext() async {
        guard !isAsking, let next else { return }
        switch next {
        case .localNetwork: askAboutLocalNetwork()
        case .adConsent: await askForConsent()
        case .tracking:
            guard let trackingGate else { return }
            tracking = .asking
            tracking = await trackingGate.ask()
        }
    }

    /// The system's questions make the app inactive, and so does a visit to
    /// Settings: either may have changed the answers.
    public func setActive(_ active: Bool) {
        guard active != isActive else { return }
        isActive = active
        guard active else { return }
        if localNetwork != .notAsked { checkLocalNetwork() }
        if tracking != .asking, let trackingGate { tracking = trackingGate.answer }
    }

    public func stop() { networkGate.stop() }

    // MARK: Ad consent

    /// The answer isn't an on or off: the form lists many choices.
    public func refreshConsent() async {
        await consentGate?.refresh()
        guard adConsent != .asking else { return }
        updateConsent()
    }

    /// For the first time, or again to change the answer.
    public func askForConsent() async {
        guard !isAsking, adConsent != nil, let consentGate else { return }
        adConsent = .asking
        await consentGate.ask()
        updateConsent()
        // The form couldn't be shown (no internet). It mustn't keep anyone
        // here: it comes up again before the first ad.
        if adConsent == .notAsked { adConsent = nil }
    }

    private func updateConsent() {
        adConsent = switch consentGate?.status {
        case .notAsked: .notAsked
        case .canChange: .canChange
        case .notNeeded, nil: nil
        }
    }

    // MARK: Local network

    private func askAboutLocalNetwork() {
        localNetwork = .asking
        checkLocalNetwork()
    }

    /// There's no way to read this permission, only to try the network. The
    /// first try brings up the question.
    private func checkLocalNetwork() {
        networkGate.check(timeout: 4) { [weak self] isReachable in
            guard let self else { return }
            if isReachable {
                localNetwork = .on
            } else if isActive {
                localNetwork = .off
            }
            // Otherwise the question is still waiting for its answer; coming
            // back from it tries again.
        }
    }
}
