import CoreGraphics
@testable import FileTransfer
import Testing
@testable import TransferFeature

struct PeerGridFitTests {
    /// The space for peers in landscape on an iPhone SE, Pro and Pro Max,
    /// with the ad showing.
    private static let areas = [
        CGSize(width: 269, height: 243), CGSize(width: 352, height: 261), CGSize(width: 434, height: 299),
    ]

    @Test(arguments: zip(areas, [4, 6, 8]))
    func `how many fit without scrolling follows from the space`(area: CGSize, capacity: Int) {
        for count in 1...12 {
            let fit = PeerGridFit(count: count, in: area)
            #expect(fit.fits == (count <= capacity), "\(count) peers")
            #expect(fit.cellSize >= PeerGridFit.minCellSize)
        }
    }

    @Test func `the first peers past the limit don't shrink the rest`() {
        let area = Self.areas[0]
        #expect(PeerGridFit(count: 5, in: area).cellSize == PeerGridFit(count: 4, in: area).cellSize)
        #expect(PeerGridFit(count: 5, in: area).rows == [2, 1, 2])
    }

    @Test(arguments: [
        (1, [1]), (2, [2]), (3, [3]), (4, [2, 2]), (5, [3, 2]), (6, [3, 3]),
    ])
    func `few peers make even, centred rows`(count: Int, rows: [Int]) {
        #expect(PeerGridFit(count: count, in: Self.areas[1]).rows == rows)
    }

    @Test func `a roomy area makes a square, not one long row`() {
        let duo = CGSize(width: 452, height: 640)
        #expect(PeerGridFit(count: 4, in: duo).rows == [2, 2])
        #expect(PeerGridFit(count: 2, in: duo).rows == [2])
    }

    @Test(arguments: [
        (5, 2, [3, 2]), (7, 3, [2, 3, 2]), (8, 3, [3, 2, 3]), (10, 4, [3, 2, 3, 2]), (12, 5, [2, 3, 2, 3, 2]),
    ])
    func `longer and shorter rows take turns`(count: Int, rowCount: Int, rows: [Int]) {
        #expect(PeerGridFit.distribute(count, over: rowCount) == rows)
    }

    @Test(arguments: 1...30, areas)
    func `cells stay inside the area, don't overlap, and are centred`(count: Int, area: CGSize) {
        let fit = PeerGridFit(count: count, in: area)
        let centers = fit.centers(width: area.width)
        #expect(centers.count == count)
        #expect(!fit.fits || fit.contentHeight <= area.height + 0.5)
        #expect(centers.allSatisfy { $0.x - fit.cellSize / 2 >= 0 && $0.x + fit.cellSize / 2 <= area.width })
        #expect(abs(centers.map(\.x).reduce(0, +) / CGFloat(count) - area.width / 2) < 0.5)
        for (index, a) in centers.enumerated() {
            for b in centers.dropFirst(index + 1) {
                #expect(abs(a.x - b.x) > fit.cellSize || abs(a.y - b.y) >= fit.cellSize + PeerGridFit.labelHeight)
            }
        }
    }

    @Test func `too many peers scroll at a readable size`() {
        let fit = PeerGridFit(count: 40, in: Self.areas[1])
        #expect(!fit.fits)
        #expect(fit.contentHeight > Self.areas[1].height)
    }

    @Test func `two peers sit side by side, also where a column would fit`() {
        // A closed Duo without the ad.
        #expect(PeerGridFit(count: 2, in: CGSize(width: 222, height: 372)).rows == [2])
    }

    @Test func `the largest iPhones get the iPhone layout, not the iPad one`() {
        func style(_ width: CGFloat, _ height: CGFloat, phone: Bool, regular: Bool) -> LandscapeStyle {
            LandscapeStyle(isPhone: phone, isRegularWidth: regular, screenSize: CGSize(width: width, height: height))
        }
        #expect(style(956, 440, phone: true, regular: true) == .phone)
        #expect(style(667, 375, phone: true, regular: false) == .phone)
        // iPhone Duo: closed it is an iPhone like any other.
        #expect(style(678, 466, phone: true, regular: false) == .phone)
        #expect(style(951, 669, phone: true, regular: true) == .heroOverCurtain)
        #expect(style(1194, 834, phone: false, regular: true) == .wide)
    }

    /// Screen width, side insets: iPhone 13 mini, 15, 17 Pro, Pro Max.
    @Test(arguments: [(812, 50), (852, 59), (874, 62), (956, 62)] as [(CGFloat, CGFloat)])
    func phoneCurtain_takesAboutHalfAndLeavesRoomForThreePeers(width: CGFloat, inset: CGFloat) {
        let size = CGSize(width: width - 2 * inset, height: 380)
        let curtain = LandscapeStyle.phone.curtainWidth(in: size, screenWidth: width, trailingInset: inset)
        #expect((width * 0.48...width / 2).contains(curtain))
        let area = CGSize(width: size.width - curtain - 2 * PeerGridFit.sideInset, height: 200)
        #expect(PeerGridFit(count: 3, in: area).rows == [3])
    }

    /// Already about half there, and the peers need the rest.
    @Test func phoneCurtain_keepsItsWidthOnSmallScreens() {
        let se = LandscapeStyle.phone.curtainWidth(in: CGSize(width: 667, height: 375), screenWidth: 667, trailingInset: 0)
        #expect(se == 366)
        let duo = LandscapeStyle.phone.curtainWidth(in: CGSize(width: 594, height: 432), screenWidth: 678, trailingInset: 0)
        #expect(duo == 340)
    }
}
