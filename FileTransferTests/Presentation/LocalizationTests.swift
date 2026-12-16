import Foundation
import Testing
@testable import FileTransfer

/// Guards the compiled String Catalog: every shipped language is bundled, and
/// plural rules resolve per language (Russian one/few/many, no plurals in CJK).
struct LocalizationTests {
    static let languages = ["en", "de", "es", "fr", "it", "pt-BR", "ru", "ja", "ko", "zh-Hans", "ar"]

    private func bundle(_ language: String) throws -> Bundle {
        let path = try #require(Bundle.main.path(forResource: language, ofType: "lproj"),
                                "\(language).lproj is not in the app bundle")
        return try #require(Bundle(path: path))
    }

    private func format(_ key: String, _ count: Int, in language: String) throws -> String {
        let format = try bundle(language).localizedString(forKey: key, value: nil, table: nil)
        // Plural rules follow the locale passed here, not the test process's.
        return String(format: format, locale: Locale(identifier: language), count)
    }

    @Test(arguments: languages.filter { $0 != "en" })
    func languageIsBundledAndTranslated(_ language: String) throws {
        // English reads straight from the source keys, so only translations are checked.
        let value = try bundle(language).localizedString(forKey: "Select a device", value: "∅", table: nil)
        #expect(value != "∅")
        #expect(value != "Select a device")
    }

    @Test func russianPluralCategories() throws {
        #expect(try format("%lld files", 1, in: "ru") == "1 файл")
        #expect(try format("%lld files", 3, in: "ru") == "3 файла")
        #expect(try format("%lld files", 5, in: "ru") == "5 файлов")
        #expect(try format("%lld files", 21, in: "ru") == "21 файл")
    }

    @Test func englishAndGermanPlurals() throws {
        #expect(try format("%lld photos", 1, in: "en") == "1 photo")
        #expect(try format("%lld photos", 2, in: "en") == "2 photos")
        #expect(try format("%lld devices connected", 1, in: "de") == "1 Gerät verbunden")
        #expect(try format("%lld devices connected", 4, in: "de") == "4 Geräte verbunden")
    }

    @Test func arabicPluralCategories() throws {
        #expect(try format("%lld files", 1, in: "ar") == "ملف واحد")
        #expect(try format("%lld files", 2, in: "ar") == "ملفان")
        #expect(try format("%lld files", 5, in: "ar") == "5 ملفات")
        #expect(try format("%lld files", 11, in: "ar") == "11 ملفًا")
        #expect(try format("%lld files", 100, in: "ar") == "100 ملف")
    }

    @Test func japaneseHasNoPluralForms() throws {
        #expect(try format("%lld files", 1, in: "ja") == "1個のファイル")
        #expect(try format("%lld files", 7, in: "ja") == "7個のファイル")
    }
}
