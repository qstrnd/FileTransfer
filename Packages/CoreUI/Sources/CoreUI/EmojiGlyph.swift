import SwiftUI
import UIKit

// MARK: - EmojiGlyph

/// An emoji drawn by its visible ink rather than its font box.
///
/// Emoji glyphs fill their box very differently: a face (🦊) fills it, while a
/// full-body side view (🦝, 🐊) is a short, wide strip sitting low in the box.
/// In an avatar circle the latter looks small and off-center. This view
/// measures each glyph's ink once, moves the ink to the center, and enlarges
/// glyphs that cover less area than a typical face, within a bound.
public struct EmojiGlyph: View {
    public let emoji: String
    /// Nominal font size — the size a face-like emoji renders at.
    public let size: CGFloat

    public init(emoji: String, size: CGFloat) {
        self.emoji = emoji
        self.size = size
    }

    public var body: some View {
        let metrics = EmojiInkMetrics.metrics(for: emoji)
        Text(emoji)
            .font(.system(size: size))
            .scaleEffect(metrics.scale)
            .offset(
                x: -metrics.inkCenterOffset.width * size * metrics.scale,
                y: -metrics.inkCenterOffset.height * size * metrics.scale
            )
    }
}

// MARK: - EmojiInkMetrics

/// Ink measurements of an emoji, normalized to its font size and cached.
struct EmojiInkMetrics: Equatable {
    /// Ink center minus box center, in multiples of the font size.
    let inkCenterOffset: CGSize
    /// Enlargement that brings the glyph's ink area up to a face emoji's.
    let scale: CGFloat

    static let identity = EmojiInkMetrics(inkCenterOffset: .zero, scale: 1)

    /// Typical face emoji ink (e.g. 🦊 🐼), as the square root of its area
    /// over the squared font size.
    private static let referenceExtent: CGFloat = 0.9
    /// Upper bounds so a wide glyph never outgrows its circle.
    private static let maxScale: CGFloat = 1.25
    private static let maxInkDimension: CGFloat = 1.15

    private static var cache: [String: EmojiInkMetrics] = [:]

    static func metrics(for emoji: String) -> EmojiInkMetrics {
        if let cached = cache[emoji] { return cached }
        let metrics = measure(emoji) ?? .identity
        cache[emoji] = metrics
        return metrics
    }

    /// Derives the metrics from an ink rectangle in font-size units. Pure, so
    /// the sizing rule is testable without rendering.
    static func metrics(inkRect ink: CGRect, boxSize box: CGSize) -> EmojiInkMetrics {
        guard ink.width > 0, ink.height > 0 else { return .identity }
        let extent = (ink.width * ink.height).squareRoot()
        var scale = max(1, referenceExtent / extent)
        scale = min(scale, maxScale, maxInkDimension / max(ink.width, ink.height))
        scale = max(1, scale)
        return EmojiInkMetrics(
            inkCenterOffset: CGSize(width: ink.midX - box.width / 2, height: ink.midY - box.height / 2),
            scale: scale
        )
    }

    /// Renders the emoji into an alpha bitmap and finds its ink bounds.
    private static func measure(_ emoji: String) -> EmojiInkMetrics? {
        let fontSize: CGFloat = 100
        let string = NSAttributedString(string: emoji, attributes: [.font: UIFont.systemFont(ofSize: fontSize)])
        let box = string.size()
        let width = Int(box.width.rounded(.up)), height = Int(box.height.rounded(.up))
        guard width > 0, height > 0 else { return nil }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { _ in
            string.draw(at: .zero)
        }
        guard let cgImage = image.cgImage else { return nil }

        var alpha = [UInt8](repeating: 0, count: width * height)
        let drawn = alpha.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue
            ) else { return false }
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }

        // Rows in `alpha` run top to bottom, matching UIKit coordinates.
        var minX = width, minY = height, maxX = -1, maxY = -1
        for y in 0..<height {
            for x in 0..<width where alpha[y * width + x] > 24 {
                minX = min(minX, x); maxX = max(maxX, x)
                minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard maxX >= minX, maxY >= minY else { return nil }

        let ink = CGRect(
            x: CGFloat(minX) / fontSize, y: CGFloat(minY) / fontSize,
            width: CGFloat(maxX - minX + 1) / fontSize, height: CGFloat(maxY - minY + 1) / fontSize
        )
        return metrics(inkRect: ink, boxSize: CGSize(width: box.width / fontSize, height: box.height / fontSize))
    }
}

#Preview {
    HStack {
        ForEach(["🦝", "🦊", "🐟", "🐊", "📱"], id: \.self) { emoji in
            ZStack {
                Circle().fill(Color(.secondarySystemGroupedBackground)).frame(width: 96, height: 96)
                EmojiGlyph(emoji: emoji, size: 48)
            }
        }
    }
    .padding()
    .background(Color(.systemGroupedBackground))
}
