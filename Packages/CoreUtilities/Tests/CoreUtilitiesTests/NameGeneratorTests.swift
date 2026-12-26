@testable import CoreUtilities
import Foundation
import Testing

struct NameGeneratorTests {
    static let translatedLanguages = ["de", "es", "fr", "it", "pt-BR", "ru", "ja", "ko", "zh-Hans", "ar"]

    @Test(arguments: translatedLanguages)
    func everyEmojiHasTranslatedNames(_ language: String) {
        for emoji in NameGenerator.emojis {
            let names = NameGenerator.names(for: emoji, language: language)
            let english = NameGenerator.names(for: emoji, language: "en")
            #expect(!names.isEmpty, "\(language) has no names for \(emoji)")
            #expect(Set(names).isDisjoint(with: english), "\(language) reuses English for \(emoji)")
            #expect(names.allSatisfy { $0 == $0.trimmingCharacters(in: .whitespaces) && !$0.contains("  ") })
        }
    }

    @Test(arguments: translatedLanguages)
    func noLanguageHasNamesForUnknownEmoji(_ language: String) {
        let known = Set(NameGenerator.emojis)
        let listed = Set(NameGenerator.localizedNames[language]?.keys.map { $0 } ?? [])
        #expect(listed == known)
    }

    @Test func generatedNameMatchesItsEmojiAndLanguage() {
        for _ in 0..<50 {
            let id = NameGenerator.generate(language: "de")
            #expect(NameGenerator.names(for: id.emoji, language: "de").contains(id.name))
        }
    }

    @Test func unknownLanguageFallsBackToEnglish() {
        #expect(NameGenerator.names(for: "🦊", language: "xx") == NameGenerator.names(for: "🦊", language: "en"))
        #expect(NameGenerator.names(for: "🦊", language: "en").contains("Cunning Fox"))
    }

    @Test func germanAdjectivesAgreeWithNounGender() {
        #expect(NameGenerator.names(for: "🦉", language: "de").contains("Weise Eule"))
        #expect(NameGenerator.names(for: "🦊", language: "de").contains("Schlauer Fuchs"))
    }
}
