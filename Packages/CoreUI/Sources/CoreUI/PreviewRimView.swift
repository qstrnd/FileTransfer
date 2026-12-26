import UIKit

/// The lit rim of a glass tile, drawn over a photo or document preview: bright
/// where light falls on it (top left), faint along the sides, with a hairline
/// edge that keeps a white page visible on a white sheet.
///
/// Drawn rather than a `UIGlassEffect`, which bends and blurs whatever is under
/// it: over a preview that distorts the picture itself. Touches pass through.
public final class PreviewRimView: UIView {

    private static let rimWidth: CGFloat = 1.5

    public struct Radii: Equatable {
        public var topLeft: CGFloat, topRight: CGFloat, bottomRight: CGFloat, bottomLeft: CGFloat

        public init(topLeft: CGFloat, topRight: CGFloat, bottomRight: CGFloat, bottomLeft: CGFloat) {
            self.topLeft = topLeft
            self.topRight = topRight
            self.bottomRight = bottomRight
            self.bottomLeft = bottomLeft
        }
    }

    /// Set these for a preview whose corners differ, such as a mosaic tile.
    public var radii: Radii {
        didSet { if radii != oldValue { setNeedsDisplay() } }
    }

    public init(cornerRadius: CGFloat) {
        radii = Radii(topLeft: cornerRadius, topRight: cornerRadius,
                      bottomRight: cornerRadius, bottomLeft: cornerRadius)
        super.init(frame: .zero)
        isOpaque = false
        backgroundColor = .clear
        contentMode = .redraw
        isUserInteractionEnabled = false
        translatesAutoresizingMaskIntoConstraints = false
    }

    public required init?(coder: NSCoder) { fatalError() }

    /// Covers `preview` with the rim, above its current subviews.
    @discardableResult
    public static func cover(_ preview: UIView, cornerRadius: CGFloat) -> PreviewRimView {
        let rim = PreviewRimView(cornerRadius: cornerRadius)
        preview.addSubview(rim)
        NSLayoutConstraint.activate([
            rim.topAnchor.constraint(equalTo: preview.topAnchor),
            rim.bottomAnchor.constraint(equalTo: preview.bottomAnchor),
            rim.leadingAnchor.constraint(equalTo: preview.leadingAnchor),
            rim.trailingAnchor.constraint(equalTo: preview.trailingAnchor),
        ])
        return rim
    }

    // Colours resolve here, so UIKit redraws the rim when the appearance changes.
    public override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        let hairline = 1 / max(traitCollection.displayScale, 1)

        context.saveGState()
        context.addPath(outline(inset: hairline + Self.rimWidth / 2).cgPath)
        context.setLineWidth(Self.rimWidth)
        context.replacePathWithStrokedPath()
        context.clip()
        let colors = [UIColor.previewRimLit, .previewRimFaint, .previewRimFaint, .previewRimReflected].map(\.cgColor)
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                     colors: colors as CFArray, locations: [0, 0.4, 0.65, 1]) {
            context.drawLinearGradient(gradient, start: .zero,
                                       end: CGPoint(x: bounds.maxX, y: bounds.maxY), options: [])
        }
        context.restoreGState()

        UIColor.previewEdge.setStroke()
        let edge = outline(inset: hairline / 2)
        edge.lineWidth = hairline
        edge.stroke()
    }

    private func outline(inset: CGFloat) -> UIBezierPath {
        let rect = bounds.insetBy(dx: inset, dy: inset)
        guard rect.width > 0, rect.height > 0 else { return UIBezierPath() }
        let limit = min(rect.width, rect.height) / 2
        func radius(_ value: CGFloat) -> CGFloat { min(max(0, value - inset), limit) }
        let topLeft = CGPoint(x: rect.minX, y: rect.minY), topRight = CGPoint(x: rect.maxX, y: rect.minY)
        let bottomRight = CGPoint(x: rect.maxX, y: rect.maxY), bottomLeft = CGPoint(x: rect.minX, y: rect.maxY)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addArc(tangent1End: topRight, tangent2End: bottomRight, radius: radius(radii.topRight))
        path.addArc(tangent1End: bottomRight, tangent2End: bottomLeft, radius: radius(radii.bottomRight))
        path.addArc(tangent1End: bottomLeft, tangent2End: topLeft, radius: radius(radii.bottomLeft))
        path.addArc(tangent1End: topLeft, tangent2End: topRight, radius: radius(radii.topLeft))
        path.closeSubpath()
        return UIBezierPath(cgPath: path)
    }
}

// MARK: - Colors

private extension UIColor {
    static var previewRimLit: UIColor { rim(light: 0.9, dark: 0.6) }
    static var previewRimFaint: UIColor { rim(light: 0.25, dark: 0.12) }
    static var previewRimReflected: UIColor { rim(light: 0.65, dark: 0.35) }

    /// Outer hairline that separates a preview from the sheet.
    static var previewEdge: UIColor {
        UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(white: 1, alpha: 0.16)
                : UIColor(white: 0, alpha: 0.14)
        }
    }

    private static func rim(light: CGFloat, dark: CGFloat) -> UIColor {
        UIColor { traits in
            UIColor(white: 1, alpha: traits.userInterfaceStyle == .dark ? dark : light)
        }
    }
}
