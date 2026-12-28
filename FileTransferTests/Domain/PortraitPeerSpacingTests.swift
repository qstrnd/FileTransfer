@testable import FileTransfer
import Foundation
import Testing
@testable import TransferFeature

struct PortraitPeerSpacingTests {
    private func spacing(_ width: CGFloat, _ height: CGFloat) -> PortraitPeerSpacing {
        PortraitPeerSpacing(cellSize: 100, width: width, height: height)
    }

    /// SE, closed Duo, Pro, Pro Max, open Duo, iPad.
    @Test(arguments: [375, 382, 402, 440, 669, 834] as [CGFloat])
    func `peers and their names stay on screen without overlapping`(width: CGFloat) {
        let result = spacing(width, 200)
        #expect(result.columnWidth <= 100 + result.columnGap)
        #expect(100 + result.columnGap + result.columnWidth <= width)
    }

    @Test func `wider iPhones put more space between columns`() {
        #expect(spacing(382, 136).columnGap > spacing(375, 136).columnGap)
        #expect(spacing(440, 136).columnGap > spacing(402, 136).columnGap)
    }

    @Test func `taller space moves rows apart but keeps the next row in sight`() {
        #expect(spacing(375, 154).rowGap == 32)
        #expect(spacing(402, 293).rowGap == 39)
        #expect(spacing(440, 340).rowGap == 56)
    }

    /// From a small iPhone with the ad to an iPad without it.
    @Test(arguments: [150, 234, 310, 374, 700] as [CGFloat])
    func `the first row sits halfway between the hero and the curtain`(height: CGFloat) {
        let result = spacing(402, height)
        let below = height - result.topGap - 127
        #expect(abs(result.topGap - below) <= 1)
    }

    @Test func `a row too tall to be centred still keeps clear of the hero`() {
        #expect(spacing(375, 120).topGap == 8)
    }

    @Test func `the last peer is centred only when it has a row to itself`() {
        let result = spacing(402, 293)
        let three = result.centers(count: 3, width: 402)
        #expect(three[0].x + three[1].x == 402)
        #expect(three[0].y == three[1].y)
        #expect(three[2] == CGPoint(x: 201, y: three[0].y + 127 + result.rowGap))
        #expect(result.contentHeight(count: 3) == 2 * 127 + result.rowGap)
        #expect(result.contentHeight(count: 0) == 0)
    }
}
