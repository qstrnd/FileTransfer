import Foundation
import Testing
@testable import FileTransfer

@MainActor
struct HowItWorksViewModelTests {
    @Test func continueWalksThroughEveryChapterThenLeaves() {
        var finished = 0
        let viewModel = HowItWorksViewModel(onFinish: { finished += 1 })
        for step in StoryStep.allCases {
            #expect(viewModel.step == step)
            #expect(finished == 0)
            viewModel.proceed()
        }
        #expect(finished == 1)
    }

    @Test func swipingNeverLeavesTheStory() {
        var finished = false
        let viewModel = HowItWorksViewModel(start: .browser, onFinish: { finished = true })
        viewModel.showNext()
        #expect(viewModel.step == .browser)
        #expect(!finished)
        viewModel.showPrevious()
        #expect(viewModel.step == .send)
    }

    @Test func storeRemembersTheStoryWasSeen() throws {
        let suite = "HowItWorksViewModelTests"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(!UserDefaultsHowItWorksStore(defaults: defaults).hasSeenStory)
        UserDefaultsHowItWorksStore(defaults: defaults).markStorySeen()
        #expect(UserDefaultsHowItWorksStore(defaults: defaults).hasSeenStory)
    }
}
