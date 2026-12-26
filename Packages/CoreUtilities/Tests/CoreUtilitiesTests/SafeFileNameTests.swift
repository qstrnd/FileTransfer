@testable import CoreUtilities
import Foundation
import Testing

struct SafeFileNameTests {
    @Test(arguments: [
        ("../../Library/Preferences/x.plist", "_.._Library_Preferences_x.plist"),
        ("/etc/passwd", "_etc_passwd"),
        ("..", nil),
        (".hidden", "hidden"),
        ("a\u{0}b\nc.txt", "abc.txt"),
        ("C:\\evil.exe", "C__evil.exe"),
        ("   ", nil),
        ("Report 2026.pdf", "Report 2026.pdf"),
        ("Фото 🦊.heic", "Фото 🦊.heic"),
    ] as [(String, String?)])
    func sanitize(raw: String, expected: String?) {
        #expect(SafeFileName.sanitize(raw) == expected)
    }

    @Test func longNamesKeepTheirExtension() throws {
        let name = try #require(SafeFileName.sanitize(String(repeating: "a", count: 500) + ".pdf"))
        #expect(name.count == SafeFileName.maxLength)
        #expect(name.hasSuffix(".pdf"))
    }

    @Test func extensions() {
        #expect(SafeFileName.sanitizeExtension("HEIC") == "heic")
        #expect(SafeFileName.sanitizeExtension("../x") == "bin")
        #expect(SafeFileName.sanitizeExtension("") == "bin")
        #expect(SafeFileName.sanitizeExtension("verylongextension") == "bin")
    }

    @Test func identifiers() {
        #expect(SafeFileName.isSafeIdentifier("3F2A9C0B1D4E4F5A8B7C6D5E4F3A2B1C"))
        #expect(SafeFileName.isSafeIdentifier(UUID().uuidString))
        #expect(!SafeFileName.isSafeIdentifier("../x"))
        #expect(!SafeFileName.isSafeIdentifier(""))
        #expect(!SafeFileName.isSafeIdentifier("a/b"))
    }
}
