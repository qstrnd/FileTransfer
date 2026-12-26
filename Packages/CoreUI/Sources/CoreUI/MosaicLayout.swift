import CoreGraphics

/// Where the tiles of a picture mosaic go: one large tile across the
/// top, the rest in a row below it. A set with more items than fit shows
/// "+N" on the last tile, so a row never scrolls sideways.
public nonisolated struct MosaicLayout: Equatable, Sendable {
    /// Tiles per row. Rows are reused while scrolling, so building every item
    /// of a 200-photo set would stall the list.
    public static let maxTiles = 4
    public static let spacing: CGFloat = 3
    /// Past this the pictures only get bigger, not clearer, and one set
    /// would fill a wide column.
    public static let maxWidth: CGFloat = 440

    /// Share of the height the large tile gets when others sit below it.
    private static let largeTileShare: CGFloat = 0.65

    public let itemCount: Int

    public init(itemCount: Int) {
        self.itemCount = itemCount
    }

    public var tileCount: Int { min(itemCount, Self.maxTiles) }

    /// Items not shown clearly, the one dimmed under "+N" included. 0 when
    /// every item has its own tile.
    public var hiddenCount: Int {
        itemCount > Self.maxTiles ? itemCount - Self.maxTiles + 1 : 0
    }

    /// Height for a width of 1. Two items stand side by side in a lower row,
    /// so neither gets too narrow a crop.
    public var heightRatio: CGFloat { tileCount == 2 ? 0.6 : 0.72 }

    /// One frame per tile, in item order. `mirrored` is for right-to-left.
    public func frames(in size: CGSize, mirrored: Bool = false) -> [CGRect] {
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
