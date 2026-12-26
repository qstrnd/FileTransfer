import UIKit

/// Tappable control showing an icon on a round, tinted glass disc above a text label.
final class TransferActionButton: UIControl {

    private let iconContainer = UIVisualEffectView()
    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private let stack: UIStackView
    private let icon: String
    private lazy var discSize = iconContainer.widthAnchor.constraint(equalToConstant: 58)
    private lazy var symbolSize = iconView.widthAnchor.constraint(equalToConstant: 26)

    /// For a low screen: a smaller disc and name.
    var isCompact = false {
        didSet { if isCompact != oldValue { updateSize() } }
    }

    init(icon: String, title: String, tint: UIColor) {
        self.icon = icon
        stack = UIStackView(arrangedSubviews: [iconContainer, titleLabel])
        super.init(frame: .zero)

        let glass = UIGlassEffect(style: .regular)
        glass.tintColor = tint.glassTint
        iconContainer.effect = glass
        iconContainer.cornerConfiguration = .capsule()
        iconContainer.isUserInteractionEnabled = false
        iconContainer.translatesAutoresizingMaskIntoConstraints = false

        iconView.tintColor = tint
        iconView.contentMode = .scaleAspectFit
        iconView.isUserInteractionEnabled = false
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconContainer.contentView.addSubview(iconView)

        titleLabel.text = title
        titleLabel.textColor = .label
        titleLabel.textAlignment = .center
        titleLabel.isUserInteractionEnabled = false

        stack.axis = .vertical
        stack.alignment = .center
        stack.isUserInteractionEnabled = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            discSize,
            iconContainer.heightAnchor.constraint(equalTo: iconContainer.widthAnchor),

            iconView.centerXAnchor.constraint(equalTo: iconContainer.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: iconContainer.centerYAnchor),
            symbolSize,
            iconView.heightAnchor.constraint(equalTo: iconView.widthAnchor),

            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 4),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -4),
        ])
        updateSize()
    }

    private func updateSize() {
        discSize.constant = isCompact ? 40 : 58
        symbolSize.constant = isCompact ? 19 : 26
        stack.spacing = isCompact ? 4 : 6
        iconView.image = UIImage(
            systemName: icon, withConfiguration: UIImage.SymbolConfiguration(pointSize: isCompact ? 17 : 22))
        titleLabel.font = .systemFont(ofSize: isCompact ? 11 : 12, weight: .medium)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.1) {
                self.iconContainer.transform = self.isHighlighted
                    ? CGAffineTransform(scaleX: 0.92, y: 0.92)
                    : .identity
            }
        }
    }

    override var isEnabled: Bool {
        didSet {
            UIView.animate(withDuration: 0.15) {
                self.alpha = self.isEnabled ? 1 : 0.32
            }
        }
    }
}
