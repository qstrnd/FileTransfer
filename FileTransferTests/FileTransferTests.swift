@testable import CoreUI
@testable import FileTransfer
import Testing

struct OnboardingViewModelTests {

    // MARK: - isValidEmoji

    @Test func singleEmoji_isValid() {
        #expect("🐟".isSingleEmoji)
        #expect("🦁".isSingleEmoji)
        #expect("🌟".isSingleEmoji)
        #expect("💻".isSingleEmoji)
        #expect("📱".isSingleEmoji)
    }

    @Test func zwjSequence_isValid() {
        #expect("👨‍👩‍👧‍👦".isSingleEmoji) // family ZWJ
        #expect("👩‍💻".isSingleEmoji)       // woman technologist
    }

    @Test func keycapEmoji_isValid() {
        #expect("1️⃣".isSingleEmoji)  // digit + variation + combining
        #expect("#️⃣".isSingleEmoji)
    }

    @Test func emojiWithVariationSelector_isValid() {
        #expect("©️".isSingleEmoji) // copyright + variation selector
        #expect("☀️".isSingleEmoji)
    }

    @Test func plainText_isInvalid() {
        #expect(!"a".isSingleEmoji)
        #expect(!"hello".isSingleEmoji)
        #expect(!"A".isSingleEmoji)
    }

    @Test func bareDigit_isInvalid() {
        // "1" has isEmoji = true but no presentation and no modifiers → rejected
        #expect(!"1".isSingleEmoji)
        #expect(!"0".isSingleEmoji)
        #expect(!"#".isSingleEmoji)
    }

    @Test func emptyString_isInvalid() {
        #expect(!"".isSingleEmoji)
    }

    @Test func whitespace_isInvalid() {
        #expect(!" ".isSingleEmoji)
        #expect(!"\n".isSingleEmoji)
    }
}
