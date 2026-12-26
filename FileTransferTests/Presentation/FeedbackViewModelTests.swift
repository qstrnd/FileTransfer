@testable import FeedbackFeature
@testable import FileTransfer
import Foundation
import Testing
@testable import TransferFeature

@MainActor
private final class SpyFeedbackGate: FeedbackGate {
    var fails = false
    private(set) var sent: [Feedback] = []
    func send(_ feedback: Feedback) async throws {
        if fails { throw URLError(.notConnectedToInternet) }
        sent.append(feedback)
    }
}

@MainActor
struct FeedbackViewModelTests {
    private let gate = SpyFeedbackGate()
    private func makeViewModel() -> FeedbackViewModel {
        FeedbackViewModel(gate: gate, appVersion: "1.0 (26)", system: "iPhone, iOS 26.0")
    }

    @Test func sendsWhatWasWrittenWithTheVersions() async {
        let viewModel = makeViewModel()
        viewModel.message = "  It works!\n"
        await viewModel.send()
        #expect(gate.sent == [Feedback(message: "It works!", appVersion: "1.0 (26)", system: "iPhone, iOS 26.0")])
        #expect(viewModel.state == .sent)
        #expect(!viewModel.hasUnsentText)
    }

    @Test func nothingWrittenCantBeSent() async {
        let viewModel = makeViewModel()
        viewModel.message = " \n"
        #expect(!viewModel.canSend)
        await viewModel.send()
        #expect(gate.sent.isEmpty)
    }

    @Test func aFailureKeepsTheTextForAnotherTry() async {
        let viewModel = makeViewModel()
        viewModel.message = "Slow today"
        gate.fails = true
        await viewModel.send()
        #expect(viewModel.state == .failed)
        #expect(viewModel.message == "Slow today")

        gate.fails = false
        await viewModel.send()
        #expect(viewModel.state == .sent)
    }
}
