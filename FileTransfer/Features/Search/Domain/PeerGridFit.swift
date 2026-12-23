import Foundation

/// Arranges peers in a fixed area: the largest cells that show every peer
/// without scrolling, or, when there are too many, a grid that scrolls.
nonisolated struct PeerGridFit: Equatable {
    let columns: Int
    let cellSize: CGFloat
    let rowSpacing: CGFloat
    let columnWidth: CGFloat
    /// False when the peers don't fit and the grid has to scroll.
    let fits: Bool

    static let maxCellSize: CGFloat = 100
    static let minCellSize: CGFloat = 56
    /// The name under the circle, with the gap above it.
    static let labelHeight: CGFloat = 27
    /// Narrower columns would cut off ordinary two-word names.
    static let minColumnWidth: CGFloat = 96
    private static let columnGap: CGFloat = 16
    private static let rowGap: ClosedRange<CGFloat> = 12...28
    private static let scrollingCellSize: CGFloat = 80

    init(count: Int, in area: CGSize) {
        let maxColumns = max(1, Int(area.width / Self.minColumnWidth))
        var best: (columns: Int, rows: Int, size: CGFloat, empty: Int)?
        for columns in 1...max(1, min(maxColumns, count)) {
            let rows = (max(count, 1) + columns - 1) / columns
            let width = area.width / CGFloat(columns) - Self.columnGap
            let height = (area.height - CGFloat(rows - 1) * Self.rowGap.lowerBound) / CGFloat(rows) - Self.labelHeight
            let size = min(Self.maxCellSize, width, height).rounded(.down)
            guard size >= Self.minCellSize else { continue }
            let empty = rows * columns - count
            // The larger cells win; between equals the more even rows, then the
            // fewer rows (two peers sit side by side).
            if let current = best, (size, -empty) < (current.size, -current.empty) { continue }
            best = (columns, rows, size, empty)
        }
        fits = best != nil
        columns = best?.columns ?? maxColumns
        cellSize = best?.size ?? Self.scrollingCellSize
        columnWidth = min(area.width / CGFloat(columns), max(cellSize + 44, Self.minColumnWidth))
        if let best, best.rows > 1 {
            let free = area.height - CGFloat(best.rows) * (best.size + Self.labelHeight)
            rowSpacing = min(max(free / CGFloat(best.rows), Self.rowGap.lowerBound), Self.rowGap.upperBound)
        } else {
            rowSpacing = 20
        }
    }
}
