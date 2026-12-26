@testable import CoreRating
@testable import Domain
@testable import FileTransfer
import Foundation
@testable import Storage
import Testing
@testable import TransferFeature

@MainActor
private final class DueStore: RatingHistoryStore {
    var history: RatingHistory?
    /// One successful transfer short of asking.
    init() {
        var history = RatingHistory(firstUse: .now.addingTimeInterval(-30 * 86_400))
        for day in 10..<14 { history.recordSuccess(at: .now.addingTimeInterval(-Double(day) * 86_400), calendar: .current) }
        self.history = history
    }
}

@MainActor
private final class SpyPrompt: RatingPromptGate {
    private(set) var askCount = 0
    func ask() { askCount += 1 }
}

/// The rating prompt from the Search screen's side: what counts as a
/// successful transfer, and what holds the prompt back.
@MainActor
struct RatingAfterTransferTests {
    private let prompt = SpyPrompt()
    private let store = DueStore()
    private let fox = Peer(displayName: "🦊 Fox", deviceID: UUID())

    private func makeViewModel(isScreenClear: @escaping () -> Bool = { true }) -> (SearchViewModel, AskForRatingUseCase) {
        let world = ScenarioWorld(scenario: AppScenario(id: .nearby, language: "en"))
        let rating = AskForRatingUseCase(
            store: store, prompt: prompt, version: "1.0", pause: { try? await Task.sleep(for: .milliseconds(5)) }
        )
        let viewModel = SearchViewModel(
            emoji: "🐟", name: "Fish", deviceID: UUID(),
            service: world.service,
            localNetworkAccessGate: ScenarioLocalNetworkAccessGate(),
            networkPathMonitor: ScenarioNetworkPathMonitor(),
            connectionHistory: world.connectionHistory,
            historyStore: world.historyStore,
            attachmentCache: TransferAttachmentCache(),
            haptics: ScenarioHaptics(),
            settingsDefaults: world.settingsDefaults,
            isScreenClear: isScreenClear,
            rating: rating,
            onBack: {}
        )
        return (viewModel, rating)
    }

    private func receiveFile(_ viewModel: SearchViewModel) throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).txt")
        try Data("hello".utf8).write(to: url)
        viewModel.fileItemReceived(transferID: "t", index: 0, totalCount: 1, at: url, name: "a.txt", from: fox)
    }

    /// Counts polls instead of measuring time (see AGENTS.md, Tests & CI).
    private func waitUntil(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<500 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return condition()
    }

    @Test func asksAfterTheReceivedFileWasClosed() async throws {
        let (viewModel, rating) = makeViewModel()
        try receiveFile(viewModel)
        #expect(await waitUntil { viewModel.receivedFiles != nil })
        #expect(!viewModel.isQuiet)
        #expect(prompt.askCount == 0)

        viewModel.receivedFiles = nil
        await rating.waiting?.value
        #expect(prompt.askCount == 1)
    }

    @Test func neverOverAnOpenScreen() async throws {
        let (viewModel, rating) = makeViewModel(isScreenClear: { false })
        try receiveFile(viewModel)
        #expect(await waitUntil { viewModel.receivedFiles != nil })
        viewModel.receivedFiles = nil
        await rating.waiting?.value
        #expect(prompt.askCount == 0)
    }

    @Test func aTransferTheSenderStoppedCountsAsAProblem() {
        let (viewModel, _) = makeViewModel()
        viewModel.fileTransferStarted(transferID: "t", totalCount: 2, from: fox)
        viewModel.transferAbandoned(transferID: "t", from: fox)
        #expect(store.history?.lastProblem != nil)
    }
}
