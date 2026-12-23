import CoreGraphics
import Testing
@testable import FileTransfer

struct HistoryMosaicLayoutTests {
    private let size = CGSize(width: 314, height: 226)

    @Test(arguments: [(0, 0, 0), (1, 1, 0), (3, 3, 0), (4, 4, 0), (5, 4, 2), (10, 4, 7), (200, 4, 197)])
    func showsUpToFourTilesAndCountsTheRest(items: Int, tiles: Int, hidden: Int) {
        let layout = HistoryMosaicLayout(itemCount: items)
        #expect(layout.tileCount == tiles)
        #expect(layout.hiddenCount == hidden)
        #expect(layout.frames(in: size).count == tiles)
    }

    @Test func oneItemFillsTheMosaic() {
        #expect(HistoryMosaicLayout(itemCount: 1).frames(in: size) == [CGRect(origin: .zero, size: size)])
    }

    @Test func twoItemsStandSideBySide() {
        let frames = HistoryMosaicLayout(itemCount: 2).frames(in: size)
        #expect(frames[0].size == frames[1].size)
        #expect(frames.allSatisfy { $0.height == size.height })
    }

    @Test(arguments: [3, 4, 9])
    func theFirstItemIsWideAndOnTop(items: Int) {
        let frames = HistoryMosaicLayout(itemCount: items).frames(in: size)
        #expect(frames[0].width == size.width)
        #expect(frames.dropFirst().allSatisfy { $0.minY > frames[0].maxY && $0.height < frames[0].height })
    }

    @Test(arguments: 1...5, [false, true])
    func tilesFillTheMosaicWithoutOverlapping(items: Int, mirrored: Bool) {
        let frames = HistoryMosaicLayout(itemCount: items).frames(in: size, mirrored: mirrored)
        let union = frames.reduce(CGRect.null) { $0.union($1) }
        #expect(abs(union.width - size.width) < 0.01 && abs(union.height - size.height) < 0.01)
        for (index, frame) in frames.enumerated() {
            #expect(frames.dropFirst(index + 1).allSatisfy { !$0.intersects(frame) })
        }
    }

    @Test func rightToLeftStartsTheLowerRowAtTheRight() {
        let frames = HistoryMosaicLayout(itemCount: 4).frames(in: size, mirrored: true)
        #expect(frames[1].minX > frames[2].minX && frames[2].minX > frames[3].minX)
    }
}
