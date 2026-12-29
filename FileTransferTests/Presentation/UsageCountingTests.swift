@testable import AdsFeature
@testable import CoreSystemInterfaces
@testable import DataExchange
@testable import Domain
@testable import FileTransfer
import Foundation
@testable import HowItWorksFeature
@testable import Storage
import Testing
@testable import TransferFeature

final class CountingUsageGate: UsageGate {
    var isOn = true
    private(set) var events: [UsageEvent] = []
    func count(_ event: UsageEvent) { if isOn { events.append(event) } }
}

private final class AnsweringNetworkGate: LocalNetworkAccessGate {
    let isReachable: Bool
    init(_ isReachable: Bool) { self.isReachable = isReachable }
    func check(timeout: TimeInterval, onResult: @escaping (Bool) -> Void) { onResult(isReachable) }
    func stop() {}
}

/// What the screens count, and when.
@MainActor
struct UsageCountingTests {
    private let usage = CountingUsageGate()
    private let fox = Peer(displayName: "🦊 Fox", deviceID: UUID())

    // MARK: First launch

    private func story(isReplay: Bool = false, isReachable: Bool = true) -> HowItWorksViewModel {
        HowItWorksViewModel(
            isReplay: isReplay,
            permissions: PermissionsViewModel(
                networkGate: AnsweringNetworkGate(isReachable), trackingGate: nil, hasAds: { false }, usage: usage, wasNetworkAsked: isReplay
            ),
            usage: usage, onFinish: {}
        )
    }

    @Test func theStoryIsCountedOnceWithTheChapterItWasSkippedIn() async {
        let story = story()
        story.showNext()
        story.skip()
        story.showPrevious()
        story.skip()
        #expect(usage.events.isEmpty, "the switch is on screen, and may be turned off")
        await story.proceed()
        await story.proceed()
        #expect(usage.events == [.storyEnded(skippedAt: "connect"), .networkChecked(isReachable: true)])
    }

    @Test func turnedOffOnFirstLaunchNothingIsCounted() async {
        let story = story()
        story.skip()
        #expect(story.permissions.sharesUsage == true)
        story.permissions.sharesUsage = false
        await story.proceed()
        await story.proceed()
        #expect(!usage.isOn && usage.events.isEmpty)
        #expect(self.story(isReplay: true).permissions.sharesUsage == false, "the menu shows the choice")
    }

    @Test(arguments: [true, false]) func aStorySeenToTheEndAndTheNetwork(isReachable: Bool) async {
        let story = story(isReachable: isReachable)
        for _ in StoryStep.allCases { await story.proceed() }
        await story.proceed()
        #expect(story.isDone)
        await story.proceed()
        #expect(usage.events == [.storyEnded(skippedAt: nil), .networkChecked(isReachable: isReachable)])
    }

    @Test func theStoryFromTheMenuIsNotCounted() {
        story(isReplay: true).skip()
        #expect(usage.events.isEmpty)
    }

    // MARK: Connecting and sending

    private func searchViewModel(browser: (any BrowserAccessGate)? = nil) throws -> SearchViewModel {
        SearchViewModel(
            emoji: "🐟", name: "Fish", deviceID: UUID(),
            service: ScenarioNearbyService(scenario: AppScenario(id: .searching, language: "en")),
            localNetworkAccessGate: ScenarioLocalNetworkAccessGate(), networkPathMonitor: ScenarioNetworkPathMonitor(),
            connectionHistory: InMemoryConnectionHistoryStore(), historyStore: TransferHistoryStore.preview,
            attachmentCache: TransferAttachmentCache(), haptics: ScenarioHaptics(),
            settingsDefaults: try #require(UserDefaults(suiteName: "UsageCountingTests-\(UUID().uuidString)")),
            browserAccessGate: browser, usage: usage, onBack: {}
        )
    }

    @Test func tellsHowAConnectionCameAbout() throws {
        let viewModel = try searchViewModel()
        viewModel.peerDiscovered(fox)
        viewModel.connect(to: fox)
        viewModel.peerConnected(fox)
        viewModel.peerConnected(fox)
        #expect(usage.events == [.connected(.asked)], "the same connection counts once")

        let owl = Peer(displayName: "🦉 Owl", deviceID: UUID())
        viewModel.peerDiscovered(owl)
        viewModel.pendingInvitationFrom = owl
        viewModel.acceptInvitation()
        viewModel.peerConnected(owl)
        #expect(usage.events == [.connected(.asked), .connected(.accepted)])
    }

    @Test func tellsTextsFromLinksAndWhereTheyCameFrom() throws {
        let viewModel = try searchViewModel()
        viewModel.sendText("nobody is connected")
        #expect(usage.events.isEmpty)
        viewModel.peerStates[fox] = .connected
        viewModel.sendText("hello")
        viewModel.sendText("https://example.com")
        viewModel.resendFromHistory(TransferRecord(peers: [fox], direction: .sent, type: .text, detail: "again"))
        #expect(usage.events == [
            .sendStarted(.text, items: 1, to: .app, from: .app),
            .sendStarted(.link, items: 1, to: .app, from: .app),
            .sendStarted(.text, items: 1, to: .app, from: .history),
        ])
    }

    // MARK: Settings

    @Test func settingsCountWhenTheyChange() throws {
        let settings = try searchViewModel().settings
        settings.historyRetention = settings.historyRetention
        settings.historyRetention = .week
        settings.autoConnect = .off
        settings.encryptsFiles = true
        #expect(usage.events == [.historyChanged(.week), .autoConnectChanged(.off), .encryptionChanged(true)])
    }
}
