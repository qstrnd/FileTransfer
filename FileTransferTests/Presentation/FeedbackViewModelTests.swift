@testable import FeedbackFeature
import Foundation
import Testing

@MainActor
private final class SpyFeedbackGate: FeedbackGate {
    var error: FeedbackError?
    private(set) var sent: [Feedback] = []
    func send(_ feedback: Feedback) async throws(FeedbackError) -> TimeInterval {
        if let error { throw error }
        sent.append(feedback)
        return FeedbackDraft.pause
    }
}

@MainActor
private final class MemoryDraftStore: FeedbackDraftStore {
    var draft = FeedbackDraft()
    func load() -> FeedbackDraft { draft }
    func save(_ draft: FeedbackDraft) { self.draft = draft }
}

/// Takes everything but "bad".
private struct FakeScreenshotGate: ScreenshotGate {
    func prepared(_ picture: Data) async -> Data? { picture == Data("bad".utf8) ? nil : Data("small ".utf8) + picture }
}

@MainActor
private final class Clock { var now = Date(timeIntervalSince1970: 1_800_000_000) }

@MainActor
struct FeedbackViewModelTests {
    private let gate = SpyFeedbackGate()
    private let store = MemoryDraftStore()
    private let clock = Clock()
    private let hour: TimeInterval = 3600

    private func makeViewModel() -> FeedbackViewModel {
        FeedbackViewModel(gate: gate, store: store, screenshotGate: FakeScreenshotGate(),
                          appVersion: "1.0 (26)", system: "iPhone, iOS 26.0", now: { [clock] in clock.now })
    }

    private func picture(_ name: String) -> Data { Data(name.utf8) }

    @Test func sendsWhatWasWrittenWithTheVersions() async {
        let viewModel = makeViewModel()
        viewModel.message = "  It works!\n"
        await viewModel.add([picture("a")])
        await viewModel.send()
        #expect(gate.sent == [Feedback(message: "It works!", screenshots: [picture("small a")], appVersion: "1.0 (26)", system: "iPhone, iOS 26.0")])
        #expect(viewModel.state == .sent)
        #expect(store.draft.message.isEmpty && store.draft.screenshots.isEmpty)
    }

    @Test func nothingWrittenCantBeSent() async {
        let viewModel = makeViewModel()
        viewModel.message = " \n"
        await viewModel.add([picture("a")])
        #expect(!viewModel.canSend())
        await viewModel.send()
        #expect(gate.sent.isEmpty)
    }

    @Test(arguments: [(FeedbackError.notDelivered, FeedbackViewModel.State.failed), (.full, .full)])
    func aRefusalKeepsEverythingForAnotherTry(error: FeedbackError, state: FeedbackViewModel.State) async {
        let viewModel = makeViewModel()
        viewModel.message = "Slow today"
        await viewModel.add([picture("a")])
        gate.error = error
        await viewModel.send()
        #expect(viewModel.state == state)
        #expect(makeViewModel().message == "Slow today")
        #expect(makeViewModel().screenshots == [picture("small a")])

        gate.error = nil
        await viewModel.send()
        #expect(viewModel.state == .sent)
    }

    @Test func moreCanBeWrittenButNotSentForADay() async {
        let first = makeViewModel()
        first.message = "One"
        await first.send()

        clock.now += 23 * hour
        let second = makeViewModel()
        second.message = "Two"
        #expect(second.wait() == hour)
        #expect(!second.canSend())
        await second.send()
        #expect(gate.sent.count == 1)

        clock.now += hour
        #expect(second.canSend())
        await second.send()
        #expect(gate.sent.count == 2)
    }

    /// The date was set forward, so the app doesn't wait. The service does.
    @Test func theServiceDecidesWhenTheDateWasChanged() async {
        let viewModel = makeViewModel()
        viewModel.message = "Again"
        gate.error = .tooSoon(wait: 5 * hour)
        await viewModel.send()
        #expect(viewModel.message == "Again")
        #expect(viewModel.wait() == 5 * hour)
        #expect(makeViewModel().wait() == 5 * hour)
    }

    @Test func aDateSetBackNeverLocksTheFormForLongerThanADay() {
        store.draft.sendsAgainAt = clock.now + 400 * 24 * hour
        #expect(makeViewModel().wait() == 24 * hour)
    }

    @Test func takesFiveScreenshots() async {
        let viewModel = makeViewModel()
        await viewModel.add([picture("bad"), picture("1"), picture("2")])
        #expect(viewModel.remainingScreenshots == 3)
        await viewModel.add((3...9).map { picture("\($0)") })
        #expect(viewModel.screenshots.count == 5)
        viewModel.removeScreenshot(at: 0)
        #expect(viewModel.screenshots.first == picture("small 2"))
        viewModel.clear()
        #expect(store.draft == FeedbackDraft())
    }
}
