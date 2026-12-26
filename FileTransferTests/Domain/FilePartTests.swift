@testable import Domain
import Foundation
import Testing

struct FilePartTests {
    @Test func aPieceBeyondTheFileIsRefused() {
        let digest = String(repeating: "a", count: 64)
        #expect(FilePart(text: "0-10/20", sha256Hex: digest)?.range == 0..<10)
        #expect(FilePart(text: "0-30/20", sha256Hex: digest) == nil)
        #expect(FilePart(text: "0-10/20", sha256Hex: "short") == nil)
    }
}
