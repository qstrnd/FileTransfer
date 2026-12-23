import CoreGraphics
import Testing
@testable import FileTransfer

struct PeerGridFitTests {
    /// The space for peers on an iPhone Pro in landscape.
    private let area = CGSize(width: 350, height: 320)

    @Test func `few peers keep the full size`() {
        for count in [1, 2, 3, 4, 6] {
            #expect(PeerGridFit(count: count, in: area).cellSize == PeerGridFit.maxCellSize)
        }
    }

    @Test func `two peers sit side by side`() {
        #expect(PeerGridFit(count: 2, in: area).columns == 2)
    }

    @Test func `four peers make an even square`() {
        #expect(PeerGridFit(count: 4, in: area).columns == 2)
    }

    @Test(arguments: 1...12, [CGSize(width: 269, height: 240), CGSize(width: 350, height: 320), CGSize(width: 434, height: 300)])
    func `a grid that fits stays inside the area`(count: Int, area: CGSize) {
        let fit = PeerGridFit(count: count, in: area)
        guard fit.fits else { return }
        let rows = CGFloat((count + fit.columns - 1) / fit.columns)
        #expect(rows * (fit.cellSize + PeerGridFit.labelHeight) + (rows - 1) * fit.rowSpacing <= area.height + 0.5)
        #expect(CGFloat(fit.columns) * fit.columnWidth <= area.width + 0.5)
        #expect(fit.cellSize < fit.columnWidth)
    }

    @Test func `too many peers scroll at a readable size`() {
        let fit = PeerGridFit(count: 40, in: area)
        #expect(!fit.fits)
        #expect(fit.columns == 3)
        #expect(fit.cellSize > PeerGridFit.minCellSize)
    }

    @Test func `the largest iPhones get the iPhone layout, not the iPad one`() {
        func style(_ width: CGFloat, _ height: CGFloat, regular: Bool, compactHeight: Bool) -> LandscapeStyle {
            LandscapeStyle(isRegularWidth: regular, isCompactHeight: compactHeight, screenSize: CGSize(width: width, height: height))
        }
        #expect(style(956, 440, regular: true, compactHeight: true) == .phone)
        #expect(style(667, 375, regular: false, compactHeight: true) == .phone)
        // iPhone Duo: inner and outer screen.
        #expect(style(951, 669, regular: true, compactHeight: false) == .wide)
        #expect(style(678, 466, regular: false, compactHeight: true) == .heroOverCurtain)
        #expect(style(1194, 834, regular: true, compactHeight: false) == .wide)
    }
}
