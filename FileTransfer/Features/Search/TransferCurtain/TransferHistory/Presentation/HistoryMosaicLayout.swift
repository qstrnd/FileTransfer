import CoreGraphics

/// Where the tiles of a history row's mosaic go: one large tile across the
/// top, the rest in a row below it. A transfer with more items than fit shows
/// "+N" on the last tile, so a row never scrolls sideways.
nonisolated struct HistoryMosaicLayout: Equatable, Sendable {
    /// Tiles per row. Rows are reused while scrolling, so building every item
    /// of a 200-photo transfer would stall the list.
    static let maxTiles = 4
    static let spacing: CGFloat = 3
    /// Past this the pictures only get bigger, not clearer, and one transfer
    /// would fill a wide column.
    static let maxWidth: CGFloat = 440

    /// Share of the height the large tile gets when others sit below it.
    private static let largeTileShare: CGFloat = 0.65

    let itemCount: Int

    var tileCount: Int { min(itemCount, Self.maxTiles) }

    /// Items not shown clearly, the one dimmed under "+N" included. 0 when
    /// every item has its own tile.
    var hiddenCount: Int {
        itemCount > Self.maxTiles ? itemCount - Self.maxTiles + 1 : 0
    }

    /// Height for a width of 1. Two items stand side by side in a lower row,
    /// so neither gets too narrow a crop.
    var heightRatio: CGFloat { tileCount == 2 ? 0.6 : 0.72 }

    /// One frame per tile, in item order. `mirrored` is for right-to-left.
    func frames(in size: CGSize, mirrored: Bool = false) -> [CGRect] {
        let bounds = CGRect(origin: .zero, size: size)
        let frames: [CGRect]
        switch tileCount {
        case 0:
            frames = []
        case 1:
            frames = [bounds]
        case 2:
            frames = Self.row(2, in: bounds)
        default:
            let largeHeight = ((size.height - Self.spacing) * Self.largeTileShare).rounded()
            let large = CGRect(x: 0, y: 0, width: size.width, height: largeHeight)
            let top = largeHeight + Self.spacing
            let rest = CGRect(x: 0, y: top, width: size.width, height: max(0, size.height - top))
            frames = [large] + Self.row(tileCount - 1, in: rest)
        }
        guard mirrored else { return frames }
        return frames.map { CGRect(x: size.width - $0.maxX, y: $0.minY, width: $0.width, height: $0.height) }
    }

    private static func row(_ count: Int, in rect: CGRect) -> [CGRect] {
        let width = max(0, (rect.width - spacing * CGFloat(count - 1)) / CGFloat(count))
        return (0..<count).map { index in
            CGRect(x: rect.minX + CGFloat(index) * (width + spacing), y: rect.minY, width: width, height: rect.height)
        }
    }
}
