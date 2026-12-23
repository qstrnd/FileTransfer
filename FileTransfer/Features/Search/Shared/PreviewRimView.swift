import UIKit

/// The lit rim of a glass tile, drawn over a photo or document preview: bright
/// where light falls on it (top left), faint along the sides, with a hairline
/// edge that keeps a white page visible on a white sheet.
///
/// Drawn rather than a `UIGlassEffect`, which bends and blurs whatever is under
/// it: over a preview that distorts the picture itself. Touches pass through.
final class PreviewRimView: UIView {

    private static let rimWidth: CGFloat = 1.5
    private let cornerRadius: CGFloat

    init(cornerRadius: CGFloat) {
        self.cornerRadius = cornerRadius
        super.init(frame: .zero)
        isOpaque = false
        backgroundColor = .clear
        contentMode = .redraw
        isUserInteractionEnabled = false
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Covers `preview` with the rim, above its current subviews.
    static func cover(_ preview: UIView, cornerRadius: CGFloat) {
        let rim = PreviewRimView(cornerRadius: cornerRadius)
        preview.addSubview(rim)
        NSLayoutConstraint.activate([
            rim.topAnchor.constraint(equalTo: preview.topAnchor),
            rim.bottomAnchor.constraint(equalTo: preview.bottomAnchor),
            rim.leadingAnchor.constraint(equalTo: preview.leadingAnchor),
            rim.trailingAnchor.constraint(equalTo: preview.trailingAnchor),
        ])
    }

    // Colours resolve here, so UIKit redraws the rim when the appearance changes.
    override func draw(_ rect: CGRect) {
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
        UIBezierPath(roundedRect: bounds.insetBy(dx: inset, dy: inset),
                     cornerRadius: max(0, cornerRadius - inset))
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
