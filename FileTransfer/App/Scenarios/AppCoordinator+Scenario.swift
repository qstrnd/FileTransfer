import HowItWorksFeature

#if DEBUG
import CoreSystem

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
            feedbackGate: ScenarioFeedbackGate(),
            searchViewModelFactory: { emoji, name, onBack in
                let viewModel = world.makeSearchViewModel(emoji: emoji, name: name, onBack: onBack)
                Task { await world.play(on: viewModel) }
                return viewModel
            }
        )
        self.scenarioWorld = world
        if scenario.id == .feedback { showFeedback() }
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
