import Foundation

/// Arranges peers in a fixed area: the largest cells that show every peer
/// without scrolling, or, when there are too many, rows that scroll. How many
/// are too many follows from the area alone: cells never get smaller than
/// `minCellSize`, so a small iPhone shows four at once and a large one eight.
///
/// Rows are centred and differ by at most one peer, longer and shorter ones
/// taking turns, so uneven numbers interlock like a honeycomb: 2-3-2, 3-2-3.
nonisolated struct PeerGridFit: Equatable {
    /// Peers in each row, top to bottom.
    let rows: [Int]
    let cellSize: CGFloat
    let columnWidth: CGFloat
    let rowSpacing: CGFloat
    /// False when the peers don't fit and the rows have to scroll.
    let fits: Bool

    static let maxCellSize: CGFloat = 100
    /// Smaller circles look crowded and are harder to tell apart.
    static let minCellSize: CGFloat = 76
    /// The name under the circle, with the gap above it.
    static let labelHeight: CGFloat = 27
    /// Narrower columns would make ordinary two-word names touch.
    static let minColumnWidth: CGFloat = 100
    /// Between the grid and the edges of the space it's given.
    static let sideInset: CGFloat = 8
    private static let columnGap: CGFloat = 10
    private static let rowGap: ClosedRange<CGFloat> = 12...28

    init(count: Int, in area: CGSize) {
        let maxColumns = max(1, Int(area.width / Self.minColumnWidth))
        /// The largest cell for this many columns and rows on screen.
        func size(columns: Int, rows: Int) -> CGFloat {
            let width = area.width / CGFloat(columns) - Self.columnGap
            let height = (area.height - CGFloat(rows - 1) * Self.rowGap.lowerBound) / CGFloat(rows) - Self.labelHeight
            return min(Self.maxCellSize, width, height).rounded(.down)
        }

        var best: (rows: [Int], size: CGFloat, fill: CGFloat)?
        for rowCount in 1...max(1, count) {
            let rows = Self.distribute(count, over: rowCount)
            let columns = rows.max() ?? 1
            guard columns <= maxColumns else { continue }
            // Two peers sit side by side wherever that fits, on every screen.
            if columns == 1, count > 1, maxColumns > 1 { continue }
            let size = size(columns: columns, rows: rowCount)
            guard size >= Self.minCellSize else { continue }
            // The larger cells win. Between equals, fewer rows,
            // unless they'd stretch clearly closer to the edges.
            let fill = max(
                CGFloat(columns) * (size + Self.columnGap) / area.width,
                CGFloat(rowCount) * (size + Self.labelHeight + Self.rowGap.lowerBound) / area.height
            )
            if let best, size < best.size || (size == best.size && fill > best.fill - 0.1) { continue }
            best = (rows, size, fill)
        }

        fits = best != nil
        rows = best?.rows ?? Self.distribute(count, over: (count + maxColumns - 1) / maxColumns)
        // Scrolling: as many whole rows on screen as the smallest cells allow.
        let rowHeight = Self.minCellSize + Self.labelHeight + Self.rowGap.lowerBound
        let visibleRows = max(1, Int((area.height + Self.rowGap.lowerBound) / rowHeight))
        cellSize = best?.size ?? max(Self.minCellSize, size(columns: maxColumns, rows: visibleRows))
        columnWidth = min(area.width / CGFloat(rows.max() ?? 1), max(cellSize + 44, Self.minColumnWidth))
        let free = area.height - CGFloat(rows.count) * (cellSize + Self.labelHeight)
        rowSpacing = min(max(free / CGFloat(rows.count), Self.rowGap.lowerBound), Self.rowGap.upperBound)
    }

    var contentHeight: CGFloat {
        CGFloat(rows.count) * (cellSize + Self.labelHeight) + CGFloat(rows.count - 1) * rowSpacing
    }

    /// Centre of every cell, name included, in order, in an area of this width
    /// and `contentHeight`.
    func centers(width: CGFloat) -> [CGPoint] {
        let cellHeight = cellSize + Self.labelHeight
        return rows.enumerated().flatMap { row, count in
            (0..<count).map { column in
                CGPoint(
                    x: width / 2 + (CGFloat(column) - CGFloat(count - 1) / 2) * columnWidth,
                    y: cellHeight / 2 + CGFloat(row) * (cellHeight + rowSpacing)
                )
            }
        }
    }

    /// Splits peers over rows that differ by at most one, the longer rows
    /// spread out between the shorter ones.
    static func distribute(_ count: Int, over rowCount: Int) -> [Int] {
        guard rowCount > 0 else { return [] }
        let extra = count % rowCount
        let even = stride(from: 0, to: rowCount, by: 2), odd = stride(from: 1, to: rowCount, by: 2)
        // With an odd number of rows, the longer ones go inside when they
        // number just enough to: 2-3-2, not 3-2-2.
        let inside = rowCount % 2 == 1 && extra == rowCount / 2
        let longer = Set((inside ? Array(odd) : Array(even) + Array(odd)).prefix(extra))
        return (0..<rowCount).map { count / rowCount + (longer.contains($0) ? 1 : 0) }
    }
}
