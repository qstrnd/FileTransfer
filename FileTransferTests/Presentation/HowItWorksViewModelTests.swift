import Foundation
import Testing
@testable import FileTransfer

@MainActor
struct HowItWorksViewModelTests {
    @Test func continueTellsTheStoryThenAsksThenLeaves() async {
        let network = FakeNetworkGate(), tracking = FakeTrackingGate(reply: .off)
        var told = 0, finished = 0
        let viewModel = HowItWorksViewModel(
            permissions: permissions(network, tracking), onStoryTold: { told += 1 }, onFinish: { finished += 1 }
        )
        for step in StoryStep.allCases {
            #expect(viewModel.page == .story(step))
            #expect(told == 0)
            await viewModel.proceed()
        }
        #expect(viewModel.page == .permissions)
        #expect(told == 1)
        #expect(network.checks == 0)

        await viewModel.proceed()
        #expect(viewModel.permissions.localNetwork == .asking)
        await viewModel.proceed()
        #expect(network.checks == 1, "The button does nothing while a question is open")
        network.answer(true)
        #expect(viewModel.permissions.localNetwork == .on)

        await viewModel.proceed()
        #expect(viewModel.permissions.tracking == .off)
        #expect(viewModel.isDone)
        #expect(finished == 0)
        await viewModel.proceed()
        #expect(finished == 1)
    }

    @Test func swipingNeverAsksOrLeaves() {
        let network = FakeNetworkGate()
        var finished = false
        let viewModel = HowItWorksViewModel(
            start: .story(.browser), permissions: permissions(network, FakeTrackingGate()), onFinish: { finished = true }
        )
        viewModel.showNext()
        viewModel.showNext()
        #expect(viewModel.page == .permissions)
        #expect(network.checks == 0)
        #expect(!finished)
        viewModel.showPrevious()
        #expect(viewModel.page == .story(.browser))
        viewModel.showPrevious()
        #expect(viewModel.page == .story(.send))
    }

    @Test func skipLeadsToThePermissionsOnFirstLaunchOnly() {
        var finished = 0
        let first = HowItWorksViewModel(permissions: permissions(), onFinish: { finished += 1 })
        first.skip()
        #expect(first.page == .permissions)
        #expect(finished == 0)
        let replay = HowItWorksViewModel(isReplay: true, permissions: permissions(), onFinish: { finished += 1 })
        replay.skip()
        #expect(finished == 1)
    }

    // MARK: Permissions

    /// The check gives up after a few seconds, but people may take longer to
    /// answer: the question makes the app inactive until they do.
    @Test func waitsForASlowAnswer() async {
        let network = FakeNetworkGate()
        let viewModel = permissions(network)
        await viewModel.askNext()
        viewModel.setActive(false)
        network.answer(false)
        #expect(viewModel.localNetwork == .asking)
        viewModel.setActive(true)
        #expect(network.checks == 2)
        network.answer(true)
        #expect(viewModel.localNetwork == .on)
    }

    @Test func noticesChangesMadeInSettings() async {
        let network = FakeNetworkGate(), tracking = FakeTrackingGate(answer: .off)
        let viewModel = permissions(network, tracking)
        await viewModel.askNext()
        network.answer(false)
        #expect(viewModel.localNetwork == .off)
        viewModel.setActive(false)
        tracking.answer = .on
        viewModel.setActive(true)
        network.answer(true)
        #expect(viewModel.localNetwork == .on)
        #expect(viewModel.tracking == .on)
    }

    @Test func returningToTheAppNeverAsksByItself() {
        let network = FakeNetworkGate()
        let viewModel = permissions(network)
        viewModel.setActive(false)
        viewModel.setActive(true)
        #expect(network.checks == 0)
        #expect(viewModel.localNetwork == .notAsked)
    }

    @Test func withoutAdsThereIsNoTrackingQuestion() {
        #expect(permissions(hasAds: false).permissions == [.localNetwork])
        let mac = PermissionsViewModel(
            networkGate: FakeNetworkGate(), trackingGate: nil, hasAds: { true }, wasNetworkAsked: false
        )
        #expect(mac.permissions == [.localNetwork])
    }

    @Test func reopenedFromTheMenuItLooksTheAnswerUp() {
        let network = FakeNetworkGate()
        let viewModel = PermissionsViewModel(
            networkGate: network, trackingGate: nil, hasAds: { false }, wasNetworkAsked: true
        )
        #expect(network.checks == 1)
        network.answer(true)
        #expect(viewModel.localNetwork == .on)
    }

    @Test func storeRemembersTheStoryWasSeen() throws {
        let suite = "HowItWorksViewModelTests"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(!UserDefaultsHowItWorksStore(defaults: defaults).hasSeenStory)
        UserDefaultsHowItWorksStore(defaults: defaults).markStorySeen()
        #expect(UserDefaultsHowItWorksStore(defaults: defaults).hasSeenStory)
    }

    private func permissions(
        _ network: FakeNetworkGate = FakeNetworkGate(), _ tracking: FakeTrackingGate = FakeTrackingGate(), hasAds: Bool = true
    ) -> PermissionsViewModel {
        PermissionsViewModel(networkGate: network, trackingGate: tracking, hasAds: { hasAds }, wasNetworkAsked: false)
    }
}

private final class FakeNetworkGate: LocalNetworkAccessGate {
    private(set) var checks = 0
    private var onResult: ((Bool) -> Void)?
    func check(timeout: TimeInterval, onResult: @escaping (Bool) -> Void) {
        checks += 1
        self.onResult = onResult
    }
    func stop() { onResult = nil }
    func answer(_ result: Bool) { onResult?(result) }
}

private final class FakeTrackingGate: TrackingPermissionGate {
    var answer: PermissionAnswer
    private let reply: PermissionAnswer
    init(answer: PermissionAnswer = .notAsked, reply: PermissionAnswer = .on) {
        self.answer = answer
        self.reply = reply
    }
    func ask() async -> PermissionAnswer {
        answer = reply
        return reply
    }
}
