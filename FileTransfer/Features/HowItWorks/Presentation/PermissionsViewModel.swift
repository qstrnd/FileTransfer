import Foundation
import Observation

/// The story's last step: what the system is about to ask, why, and what the
/// user answered. One button asks the questions one after the other.
@Observable
final class PermissionsViewModel {
    enum Permission: CaseIterable, Sendable {
        case localNetwork, tracking
    }

    private(set) var localNetwork: PermissionAnswer
    private(set) var tracking: PermissionAnswer

    private let networkGate: any LocalNetworkAccessGate
    private let trackingGate: (any TrackingPermissionGate)?
    private let hasAds: () -> Bool
    /// False while a system question covers the app.
    private var isActive = true

    /// - Parameters:
    ///   - trackingGate: Nil where there are no ads (Mac).
    ///   - hasAds: False for people who bought Remove Ads: they aren't asked.
    ///   - wasNetworkAsked: The system has already asked about the local
    ///     network, so looking the answer up can't bring up its question.
    init(
        networkGate: any LocalNetworkAccessGate,
        trackingGate: (any TrackingPermissionGate)?,
        hasAds: @escaping () -> Bool,
        wasNetworkAsked: Bool
    ) {
        self.networkGate = networkGate
        self.trackingGate = trackingGate
        self.hasAds = hasAds
        localNetwork = .notAsked
        tracking = trackingGate?.answer ?? .notAsked
        if wasNetworkAsked { askAboutLocalNetwork() }
    }

    var permissions: [Permission] {
        trackingGate != nil && hasAds() ? [.localNetwork, .tracking] : [.localNetwork]
    }

    func answer(_ permission: Permission) -> PermissionAnswer {
        switch permission {
        case .localNetwork: localNetwork
        case .tracking: tracking
        }
    }

    /// The one the button asks about next; nil once all are answered.
    var next: Permission? { permissions.first { answer($0) == .notAsked } }
    var isAsking: Bool { permissions.contains { answer($0) == .asking } }

    func askNext() async {
        guard !isAsking, let next else { return }
        switch next {
        case .localNetwork: askAboutLocalNetwork()
        case .tracking:
            guard let trackingGate else { return }
            tracking = .asking
            tracking = await trackingGate.ask()
        }
    }

    /// The system's questions make the app inactive, and so does a visit to
    /// Settings: either may have changed the answers.
    func setActive(_ active: Bool) {
        guard active != isActive else { return }
        isActive = active
        guard active else { return }
        if localNetwork != .notAsked { checkLocalNetwork() }
        if tracking != .asking, let trackingGate { tracking = trackingGate.answer }
    }

    func stop() { networkGate.stop() }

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
