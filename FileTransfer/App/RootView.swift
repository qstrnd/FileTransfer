import SwiftUI

struct RootView: View {
    @State private var coordinator: AppCoordinator
    @Namespace private var hero

    init(coordinator: AppCoordinator = RootView.launchCoordinator()) {
        _coordinator = State(initialValue: coordinator)
    }

    /// The live app, or in Debug builds the scenario named by `-FTScenario`.
    private static func launchCoordinator() -> AppCoordinator {
        #if DEBUG
        if let scenario = AppScenario.fromLaunchArguments() {
            return AppCoordinator(scenario: scenario)
        }
        #endif
        return AppCoordinator()
    }

    /// An invisible element UI tests wait for: the scenario has played out
    /// and the screen shows its final state (see `AppStoreScreenshots`).
    @ViewBuilder
    private var scenarioSettledMarker: some View {
        #if DEBUG
        if coordinator.scenarioWorld?.isSettled == true {
            Color.clear
                .frame(width: 1, height: 1)
                .accessibilityElement()
                .accessibilityIdentifier("scenario.settled")
        }
        #endif
    }

    /// Scenario mode renders every state without animating into it, so
    /// snapshots and screenshots are the same on every run.
    private var isScenario: Bool {
        #if DEBUG
        coordinator.scenarioWorld != nil
        #else
        false
        #endif
    }

    var body: some View {
        ZStack {
            if let vm = coordinator.searchViewModel {
                SearchView(viewModel: vm, namespace: hero, adBanner: coordinator.adBanner, adCard: coordinator.adCard)
                    .transition(.opacity)
                    .zIndex(1)
            } else {
                OnboardingView(
                    onProceed: coordinator.proceedFromOnboarding,
                    namespace: hero,
                    initialProfile: coordinator.savedProfile,
                    deviceInfo: coordinator.onboardingDeviceInfo
                )
                    .transition(.opacity)
                    .zIndex(0)
            }
        }
        .animation(.spring(response: 0.55, dampingFraction: 0.85),
                   value: coordinator.searchViewModel == nil)
        .onOpenURL { coordinator.handleOpenURL($0) }
        .environment(\.freezesMotion, isScenario)
        .overlay(alignment: .topLeading) { scenarioSettledMarker }
        .transaction { if isScenario { $0.animation = nil; $0.disablesAnimations = true } }
    }
}

#Preview {
    RootView()
}
