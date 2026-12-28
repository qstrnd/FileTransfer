import Foundation

/// Space between peers in portrait's two columns. Peers keep their size there;
/// what a larger screen adds goes between them.
nonisolated struct PortraitPeerSpacing: Equatable {
    let cellSize: CGFloat
    /// Between two circles in a row.
    let columnGap: CGFloat
    /// Room for a cell and its name, which may be wider than the circle.
    let columnWidth: CGFloat
    /// Between a name and the circle below it.
    let rowGap: CGFloat
    /// From the hero's name to the first row, which sits halfway between the
    /// hero and the curtain (or the ad). The other rows follow below it.
    let topGap: CGFloat

    private static let labelHeight: CGFloat = 27
    /// Circle to screen edge, so the outer peers don't look pushed out.
    private static let edge: CGFloat = 36
    /// Further apart, two peers stop reading as one row.
    private static let maxColumnGap: CGFloat = 132
    private static let rowGaps: ClosedRange<CGFloat> = 32...56
    /// How much of the next row stays in sight above the curtain, as the hint
    /// that there is more to scroll to.
    private static let peek: CGFloat = 44
    /// Where even one row is too tall to be centred.
    private static let minTopGap: CGFloat = 8

    /// - Parameters:
    ///   - width: The width the two columns share.
    ///   - height: From the hero's name to the collapsed curtain (or the ad).
    init(cellSize: CGFloat, width: CGFloat, height: CGFloat) {
        self.cellSize = cellSize
        // Never less than an even split, which is wider than the limit on
        // iPhone Duo's inner screen and on iPad.
        let evenGap = (width - 2 * 16) / 2 - cellSize
        let gap = max(evenGap, min(width - 2 * cellSize - 2 * Self.edge, Self.maxColumnGap))
        columnGap = gap
        let sideSpace = (width - 2 * cellSize - gap) / 2
        columnWidth = max(cellSize, cellSize + min(gap, 2 * (sideSpace - 8)))

        let free = height - (cellSize + Self.labelHeight)
        topGap = max(Self.minTopGap, (free / 2).rounded(.down))
        let spare = free - topGap - Self.peek
        rowGap = min(max(spare, Self.rowGaps.lowerBound), Self.rowGaps.upperBound).rounded(.down)
    }

    private static let columns = 2
    private var rowHeight: CGFloat { cellSize + Self.labelHeight }

    func contentHeight(count: Int) -> CGFloat {
        let rows = (count + Self.columns - 1) / Self.columns
        return max(0, CGFloat(rows) * (rowHeight + rowGap) - rowGap)
    }

    /// Centre of every cell, name included, in order. The last peer sits in
    /// the middle when it has a row to itself.
    func centers(count: Int, width: CGFloat) -> [CGPoint] {
        (0..<count).map { index in
            let row = index / Self.columns
            let isAlone = index == count - 1 && count % Self.columns == 1
            let side: CGFloat = isAlone ? 0 : (index % Self.columns == 0 ? -1 : 1)
            return CGPoint(
                x: width / 2 + side * (cellSize + columnGap) / 2,
                y: CGFloat(row) * (rowHeight + rowGap) + rowHeight / 2
            )
        }
    }
}
