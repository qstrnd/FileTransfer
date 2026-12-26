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
        #expect(ByteRangeSet(text: set.text, size: .max) == set)
        #expect(ByteRangeSet(text: "", size: 0) == ByteRangeSet())
        for bad in ["5", "9-3", "-1-4", "1-2,", "a-b"] { #expect(ByteRangeSet(text: bad, size: 100) == nil) }
    }

    /// They come from another device, which could name any number.
    @Test func rangesOutsideTheFileAreRefused() {
        #expect(ByteRangeSet(text: "0-101", size: 100) == nil)
        #expect(ByteRangeSet(text: "\(Int64.max - 1)-\(Int64.max)", size: 100) == nil)
        let many = (0..<2_000).map { "\($0 * 2)-\($0 * 2 + 1)" }.joined(separator: ",")
        #expect(ByteRangeSet(text: many, size: 10_000) == nil)
    }

    @Test func piecesAtTheEndOfTheNumbersDontOverflow() {
        let end = ByteRangeSet([Int64.max - 10..<Int64.max])
        #expect(end.pieces(of: 32 << 20) == [Int64.max - 10..<Int64.max])
    }
}
