@testable import CoreRating
@testable import FileTransfer
import Foundation
import Testing
@testable import TransferFeature

@MainActor
private final class MemoryStore: RatingHistoryStore {
    var history: RatingHistory?
}

@MainActor
private final class SpyPrompt: RatingPromptGate {
    private(set) var askCount = 0
    func ask() { askCount += 1 }
}

@MainActor
struct AskForRatingUseCaseTests {
    private let store = MemoryStore()
    private let prompt = SpyPrompt()
    private let start = Date(timeIntervalSince1970: 1_800_014_400)

    /// Ten days into using the app, one success short of asking.
    private func makeUseCase(successes: Int = 4) -> AskForRatingUseCase {
        var history = RatingHistory(firstUse: start)
        for day in 0..<successes { history.recordSuccess(at: start.addingTimeInterval(Double(day) * 86_400), calendar: .current) }
        store.history = history
        return AskForRatingUseCase(
            store: store, prompt: prompt, version: "1.0",
            now: { [start] in start.addingTimeInterval(10 * 86_400) },
            pause: { await Task.yield() }
        )
    }

    @Test func asksOnceTheScreenIsQuietForTwoSeconds() async {
        let useCase = makeUseCase()
        // Quiet, then something opens, then quiet for good.
        var checks = 0
        useCase.succeeded { checks += 1; return checks != 3 }
        await useCase.waiting?.value
        #expect(prompt.askCount == 1)
        #expect(checks == 3 + AskForRatingUseCase.quietChecks)
        #expect(store.history?.lastRequestVersion == "1.0")
    }

    @Test func givesUpWhenTheScreenStaysBusyAndTriesAfterTheNextSuccess() async {
        let useCase = makeUseCase()
        useCase.succeeded { false }
        await useCase.waiting?.value
        #expect(prompt.askCount == 0)
        #expect(store.history?.lastRequest == nil)

        useCase.succeeded { true }
        await useCase.waiting?.value
        #expect(prompt.askCount == 1)
    }

    @Test func aFailureWhileWaitingStopsIt() async {
        let useCase = makeUseCase()
        useCase.succeeded { true }
        let waiting = useCase.waiting
        useCase.failed()
        await waiting?.value
        #expect(prompt.askCount == 0)
    }

    @Test func staysSilentUntilItsTime() {
        let useCase = makeUseCase(successes: 2)
        useCase.succeeded { true }
        #expect(useCase.waiting == nil)
        #expect(store.history?.successes == 3)
    }

    @Test func theFirstLaunchStartsTheWeek() {
        _ = AskForRatingUseCase(store: store, prompt: prompt, version: "1.0", now: { [start] in start })
        #expect(store.history == RatingHistory(firstUse: start))
    }

    @Test func historySurvivesARestart() throws {
        let suite = "AskForRatingUseCaseTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var history = RatingHistory(firstUse: start)
        history.recordSuccess(at: start, calendar: .current)
        history.recordRequest(at: start, version: "1.0")
        UserDefaultsRatingHistoryStore(defaults: defaults).history = history
        #expect(UserDefaultsRatingHistoryStore(defaults: defaults).history == history)
    }
}
