@testable import Domain
import Foundation
import Testing

struct ConnectionRequestQueueTests {
    // `#expect` can't call something that changes the value.
    private func expect<T: Equatable>(_ got: T, _ wanted: T, at place: SourceLocation = #_sourceLocation) {
        #expect(got == wanted, sourceLocation: place)
    }

    private func peer(_ number: Int) -> Peer {
        Peer(displayName: "\(number)", deviceID: UUID(), keyFingerprint: "key \(number)")
    }

    @Test func onlySoManyWait_inOrder() {
        var queue = ConnectionRequestQueue()
        let peers = (0..<7).map(peer)
        expect(queue.add(peers[0], shown: nil), .show)
        for next in peers[1...4] { expect(queue.add(next, shown: peers[0]), .wait) }
        expect(queue.add(peers[5], shown: peers[0]), .refuse)
        expect(queue.add(peers[1], shown: peers[0]), .wait)
        #expect(queue.waiting == Array(peers[1...4]))
        expect(queue.next(), peers[1])
    }

    /// Between two prompts nothing is on screen, but others were first.
    @Test func nobodyOvertakesTheQueue() {
        var queue = ConnectionRequestQueue()
        let peers = (0..<3).map(peer)
        _ = queue.add(peers[1], shown: peers[0])
        expect(queue.add(peers[2], shown: nil), .wait)
    }

    /// Nor does one that arrives right after an answer, where another tap may land.
    @Test func aRequestAfterAnAnswer_waitsForThePause() {
        var queue = ConnectionRequestQueue()
        let fox = peer(0)
        expect(queue.add(fox, shown: nil, isPausing: true), .wait)
        expect(queue.next(), fox)
    }

    @Test func refusalsAreForgottenInTime_orWhenLetIn() {
        var queue = ConnectionRequestQueue()
        let fox = peer(0), start = Date.now
        for _ in 0..<3 { queue.turnedDown(fox, now: start) }
        expect(queue.add(fox, shown: nil, now: start), .refuse)
        expect(queue.add(fox, shown: nil, now: start + 601), .show)
        for _ in 0..<3 { queue.turnedDown(fox, now: start) }
        queue.accepted(fox)
        expect(queue.add(fox, shown: nil, now: start), .show)
    }

    /// Making up a new key for each request doesn't help.
    @Test func manyRefusals_countForEveryone() {
        var queue = ConnectionRequestQueue()
        for number in 0..<10 { queue.turnedDown(peer(number)) }
        expect(queue.add(peer(11), shown: nil), .refuse)
    }
}
