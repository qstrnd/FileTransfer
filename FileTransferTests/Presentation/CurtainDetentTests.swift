@testable import FileTransfer
import Foundation
import Testing
@testable import TransferFeature

/// Where the transfer curtain settles when a drag ends. Offsets grow downward:
/// expanded 0, collapsed (middle) 400, minimized 560.
@MainActor
struct CurtainDetentTests {
    let detents: [CGFloat] = [0, 400, 560]

    private func rest(_ offset: CGFloat, velocity: CGFloat = 0) -> CGFloat {
        TransferCurtainViewController.detent(for: offset, velocity: velocity, detents: detents)
    }

    @Test func slowReleaseSettlesOnNearest() {
        #expect(rest(150) == 0)
        #expect(rest(330) == 400)
        #expect(rest(470) == 400)
        #expect(rest(500) == 560)
    }

    @Test func flingDownFromCollapsedMinimizes() {
        #expect(rest(410, velocity: 900) == 560)
    }

    @Test func flingDownFromExpandedStopsAtCollapsed() {
        #expect(rest(40, velocity: 900) == 400)
    }

    @Test func flingUpFromMinimizedStopsAtCollapsed() {
        #expect(rest(550, velocity: -900) == 400)
    }

    @Test func flingUpFromCollapsedExpands() {
        #expect(rest(390, velocity: -900) == 0)
    }

    @Test func flingPastTheEndsStaysAtTheEnds() {
        #expect(rest(560, velocity: 900) == 560)
        #expect(rest(0, velocity: -900) == 0)
    }

    @Test func minimizedEqualToCollapsedActsAsTwoDetents() {
        let two = TransferCurtainViewController.detent(for: 410, velocity: 900, detents: [0, 400, 400])
        #expect(two == 400)
    }

    private func listDragMovesSheet(_ distance: CGFloat, isOpen: Bool, startedAtTop: Bool = true, isAtTop: Bool = true) -> Bool {
        TransferCurtainViewController.listDragMovesSheet(
            distance: distance, isOpen: isOpen, startedAtTop: startedAtTop, isAtTop: isAtTop)
    }

    @Test func aSwipeOnTheListRaisesTheSheetBeforeItScrolls() {
        #expect(listDragMovesSheet(-10, isOpen: false))
        #expect(!listDragMovesSheet(-10, isOpen: true))
    }

    @Test func pullingDownFromTheTopOfTheListLowersTheSheet() {
        #expect(listDragMovesSheet(10, isOpen: true))
        #expect(listDragMovesSheet(10, isOpen: false))
        #expect(!listDragMovesSheet(10, isOpen: true, isAtTop: false))
    }

    @Test func scrollingBackToTheTopLeavesTheSheetOpen() {
        #expect(!listDragMovesSheet(10, isOpen: true, startedAtTop: false, isAtTop: true))
    }

    @Test(arguments: [(0.0, false, false), (0.5, false, false), (0.7, false, true), (1, true, true), (0.5, true, true), (0.3, true, false)])
    func adMovesToTheBottomAsTheSheetOpens(progress: CGFloat, isDocked: Bool, docks: Bool) {
        #expect(TransferCurtainViewController.docksAccessory(progress: progress, isDocked: isDocked) == docks)
    }
}
