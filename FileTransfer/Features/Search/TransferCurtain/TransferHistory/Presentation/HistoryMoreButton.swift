import UIKit

/// Small circular "⋯ more" glass overflow button for a history cell.
///
/// Its touch area is inflated beyond the visible circle so the small control
/// stays easy to hit.
final class HistoryMoreButton: UIButton {

    private static let diameter: CGFloat = 30
    /// Extra tappable margin around the visible circle, on every side.
    private static let hitInset: CGFloat = 12

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false

        var glass = UIButton.Configuration.glass()
        glass.cornerStyle = .capsule
        glass.contentInsets = .zero
        glass.image = UIImage(systemName: "ellipsis",
                              withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold))
        glass.baseForegroundColor = .secondaryLabel
        configuration = glass

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: Self.diameter),
            heightAnchor.constraint(equalToConstant: Self.diameter),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    // Enlarge the hit area beyond the visible bounds so the small circle stays
    // comfortable to tap.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: -Self.hitInset, dy: -Self.hitInset).contains(point)
    }
}
