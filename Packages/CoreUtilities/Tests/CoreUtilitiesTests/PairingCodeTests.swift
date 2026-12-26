@testable import CoreUtilities
import Foundation
import Testing

struct PairingCodeTests {
    @Test func fiveWrongCodesChangeTheCodeAndLockEveryoneOut() {
        var code = PairingCode()
        let first = code.value
        let wrong = first == "0000" ? "1111" : "0000"
        let now = Date(timeIntervalSince1970: 1_000)
        for _ in 1..<PairingCode.attemptsBeforeLock { #expect(code.check(wrong, now: now) == .wrong) }
        #expect(code.check(wrong, now: now) == .locked(seconds: 30))
        // Even the right code waits, or guessing on would tell when it's hit.
        #expect(code.check(code.value, now: now.addingTimeInterval(10)) == .locked(seconds: 20))
        #expect(code.check(code.value, now: now.addingTimeInterval(31)) == .accepted)
    }

    @Test func locksGetLongerUpToALimit() {
        var code = PairingCode()
        var now = Date(timeIntervalSince1970: 1_000)
        var waits: [Int] = []
        for _ in 0..<7 {
            for _ in 0..<PairingCode.attemptsBeforeLock {
                if case .locked(let seconds) = code.check("no", now: now) { waits.append(seconds) }
            }
            now.addTimeInterval(PairingCode.longestLock + 1)
        }
        #expect(waits == [30, 60, 120, 240, 480, 600, 600])
    }

    @Test func tokensMatchOnlyWhenEqual() {
        let token = AccessToken.make(length: 16)
        #expect(token.count == 16)
        #expect(AccessToken.matches(token, token))
        #expect(!AccessToken.matches(token, AccessToken.make(length: 16)))
        #expect(!AccessToken.matches(String(token.dropLast()), token))
        #expect(!AccessToken.matches("", ""))
    }
}
