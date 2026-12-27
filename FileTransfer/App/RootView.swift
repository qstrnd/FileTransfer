import CoreUI
import FeedbackFeature
import HowItWorksFeature
import OnboardingFeature
import ShareHandoff
import SwiftUI
import TransferFeature

struct RootView: View {
    @State private var coordinator: AppCoordinator
    @Namespace private var hero

    /// Made once: SwiftUI creates this view again and again, and a second
    /// coordinator would answer the app's events as well, with connections of
    /// its own under this device's name.
    private static let launched = launchCoordinator()

    init(coordinator: AppCoordinator = RootView.launched) {
        _coordinator = State(initialValue: coordinator)
    }

    /// The live app, or in Debug builds the scenario named by `-FTScenario`.
    private static func launchCoordinator() -> AppCoordinator {
        #if DEBUG
        if let scenario = AppScenario.fromLaunchArguments() {
            return AppCoordinator(scenario: scenario)
        }
        #endif
        return AppCoordinator(usage: TelemetryDeckUsageService())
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
                .task { await ScenarioWindowPicture.saveIfAsked() }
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
            if let vm = coordinator.visibleSearch {
                SearchView(viewModel: vm, namespace: hero, adBanner: coordinator.adBanner, adCard: coordinator.adCard,
                           onShowHowItWorks: coordinator.replayStory, onShowPermissions: coordinator.showPermissions,
                           onShowPrivacyPolicy: coordinator.showPrivacyPolicy, onSendFeedback: coordinator.showFeedback)
                    .transition(.opacity)
                    .zIndex(1)
            } else if let story = coordinator.firstLaunchStory {
                HowItWorksView(viewModel: story)
                    .transition(.opacity)
                    .zIndex(2)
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
                   value: coordinator.visibleSearch == nil)
        .fullScreenCover(isPresented: Binding(
            get: { coordinator.replayedStory != nil },
            set: { if !$0 { coordinator.replayedStory = nil } }
        )) {
            if let story = coordinator.replayedStory { HowItWorksView(viewModel: story) }
        }
        .sheet(item: $coordinator.feedback) { feedback in
            FeedbackView(viewModel: feedback, onClose: { coordinator.feedback = nil })
        }
        .sheet(item: $coordinator.webPage) { page in
            WebPageView(url: page.url).ignoresSafeArea()
        }
        .onOpenURL { coordinator.handleOpenURL($0) }
        // It would hide what was just shared.
        .onChange(of: coordinator.searchViewModel?.pendingSharedItems?.id) { _, shared in
            if shared != nil { coordinator.replayedStory = nil; coordinator.feedback = nil; coordinator.webPage = nil }
        }
        .environment(\.freezesMotion, isScenario)
        .overlay(alignment: .topLeading) { scenarioSettledMarker }
        .transaction { if isScenario { $0.animation = nil; $0.disablesAnimations = true } }
    }
}

#Preview {
    RootView()
}
