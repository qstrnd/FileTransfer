import Foundation
import Testing
@testable import FileTransfer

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
        #expect(spacing(375, 130).rowGap == 32)
        #expect(spacing(402, 210).rowGap == 39)
        #expect(spacing(440, 255).rowGap == 56)
    }
}
