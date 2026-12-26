@testable import CoreUtilities
import Foundation
import Testing

struct ByteRangeSetTests {
    @Test func rangesThatTouchBecomeOne() {
        var set = ByteRangeSet([0..<10, 20..<30])
        set.insert(10..<20)
        #expect(set.ranges == [0..<30])
        set.insert(5..<25)
        #expect(set.ranges == [0..<30])
        #expect(set.count == 30)
    }

    @Test func whatIsMissingIsTheRest() {
        #expect(ByteRangeSet([10..<20, 30..<40]).missing(of: 50).ranges == [0..<10, 20..<30, 40..<50])
        #expect(ByteRangeSet([0..<50]).missing(of: 50).ranges.isEmpty)
        #expect(ByteRangeSet().missing(of: 50).ranges == [0..<50])
        #expect(ByteRangeSet().missing(of: 0).ranges.isEmpty)
    }

    @Test func removingFromTheMiddleLeavesBothEnds() {
        var set = ByteRangeSet([0..<30])
        set.remove(10..<20)
        #expect(set.ranges == [0..<10, 20..<30])
    }

    @Test func piecesCoverEverythingOnce() {
        let pieces = ByteRangeSet([5..<30, 40..<41]).pieces(of: 10)
        #expect(pieces == [5..<15, 15..<25, 25..<30, 40..<41])
    }

    @Test func textGoesBothWays() {
        let set = ByteRangeSet([0..<10, 6_000_000_000..<7_000_000_000])
        #expect(ByteRangeSet(text: set.text) == set)
        #expect(ByteRangeSet(text: "") == ByteRangeSet())
        for bad in ["5", "9-3", "-1-4", "1-2,", "a-b"] { #expect(ByteRangeSet(text: bad) == nil) }
    }
}
