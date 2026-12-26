import CoreGraphics
@testable import CoreUI
@testable import FileTransfer
@testable import OnboardingFeature
import Testing

struct OnboardingNameCapitalizationTests {

    @Test func capitalizesFirstLetterOfEachWord() {
        #expect(OnboardingViewModel.capitalizingWords("fantastic fish") == "Fantastic Fish")
    }

    @Test func keepsTheRestOfEachWordAsTyped() {
        #expect(OnboardingViewModel.capitalizingWords("john mcClane") == "John McClane")
        #expect(OnboardingViewModel.capitalizingWords("ANDY") == "ANDY")
    }

    @Test func preservesWhitespaceIncludingTrailingSpace() {
        // A trailing space must survive so the user can keep typing the next word.
        #expect(OnboardingViewModel.capitalizingWords("andy ") == "Andy ")
        #expect(OnboardingViewModel.capitalizingWords("  a  b") == "  A  B")
    }

    @Test func leavesNonLetterStartsAlone() {
        #expect(OnboardingViewModel.capitalizingWords("andy's 2nd mac") == "Andy's 2nd Mac")
    }
}

@MainActor
struct EmojiInkMetricsTests {

    @Test func faceLikeInkIsNotEnlarged() {
        let m = EmojiInkMetrics.metrics(
            inkRect: CGRect(x: 0.05, y: 0.1, width: 0.95, height: 0.95),
            boxSize: CGSize(width: 1.05, height: 1.15)
        )
        #expect(m.scale == 1)
    }

    @Test func shortWideInkIsEnlargedButStaysWithinBounds() {
        // Raccoon-like: full width, about half the height, sitting low.
        let m = EmojiInkMetrics.metrics(
            inkRect: CGRect(x: 0.04, y: 0.45, width: 0.97, height: 0.55),
            boxSize: CGSize(width: 1.05, height: 1.15)
        )
        #expect(m.scale > 1)
        #expect(0.97 * m.scale <= 1.15 + 0.0001)
        // Ink sits below the box center, so it must be moved up.
        #expect(m.inkCenterOffset.height > 0)
    }

    @Test func raccoonIsMeasuredAsLowAndWide() {
        let m = EmojiInkMetrics.metrics(for: "🦝")
        #expect(m.scale > 1)
    }
}
