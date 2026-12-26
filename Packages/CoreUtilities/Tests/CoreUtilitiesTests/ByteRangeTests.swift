@testable import CoreUtilities
import Foundation
import Testing

struct ByteRangeTests {
    @Test(arguments: [
        (nil, ByteRange.Answer.whole),
        ("bytes=0-99", .part(0..<100)),
        ("bytes=900-", .part(900..<1_000)),
        ("bytes=-50", .part(950..<1_000)),
        ("bytes=900-5000", .part(900..<1_000)),
        ("bytes=1000-", .unsatisfiable),
        ("bytes=5-2", .whole),
        ("bytes=0-1,5-6", .whole),
        ("bytes=x-", .whole),
        ("bytes=0-9223372036854775807", .part(0..<1_000)),
    ] as [(String?, ByteRange.Answer)])
    func range(_ header: String?, _ expected: ByteRange.Answer) {
        #expect(ByteRange.parse(header, size: 1_000) == expected)
    }
}
