import HowItWorksFeature

#if DEBUG
import CoreSystem
import FeedbackFeature

import Foundation

extension AppCoordinator {
    /// The app wired to a scenario instead of the network, StoreKit and the
    /// user's saved data. The Search screen plays the scenario's script as
    /// soon as it starts.
    convenience init(scenario: AppScenario) {
        let world = ScenarioWorld(scenario: scenario)
        self.init(
            service: world.service,
            connectionHistory: world.connectionHistory,
            profileStore: world.profileStore,
            howItWorksStore: ScenarioHowItWorksStore(),
            historyStore: world.historyStore,
            adBanner: world.adBanner,
            trackingGate: ScenarioTrackingPermissionGate(),
            localNetworkGate: { ScenarioLocalNetworkAccessGate() },
            feedbackGate: ScenarioFeedbackGate(isFull: scenario.id == .feedbackFull),
            feedbackDraftStore: ScenarioFeedbackDraftStore(scenario: scenario),
            usage: ScenarioUsageGate(),
            searchViewModelFactory: { emoji, name, onBack in
                let viewModel = world.makeSearchViewModel(emoji: emoji, name: name, onBack: onBack)
                Task { await world.play(on: viewModel) }
                return viewModel
            }
        )
        self.scenarioWorld = world
        switch scenario.id {
        case .feedback, .feedbackWaiting: showFeedback()
        case .feedbackFull, .feedbackSent:
            showFeedback()
            Task { await feedback?.send() }
        default: break
        }
        if let story = scenario.story {
            showFirstLaunchStory(from: story, permissionsOnly: scenario.id == .permissions)
            if story == .permissions {
                Task { await firstLaunchStory?.permissions.askNext() }
            }
        }
        let device = scenario.device
        onboardingDeviceInfo = { DeviceInfo.Identity(emoji: device.emoji, name: device.name) }
    }
}
#endif
