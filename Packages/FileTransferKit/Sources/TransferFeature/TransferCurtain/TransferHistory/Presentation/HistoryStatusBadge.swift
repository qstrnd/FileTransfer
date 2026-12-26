import Domain
import UIKit

/// Pill-shaped badge showing transfer direction.
/// Green "↓ Received" or blue "↑ Sent" on tinted glass, so a photo under it
/// shows through.
final class HistoryStatusBadge: UIView {

    private let glassView = UIVisualEffectView()
    private let iconView = UIImageView()
    private let textLabel = UILabel()
    private var contentStack: UIStackView!

    override var intrinsicContentSize: CGSize {
        let s = contentStack.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        return CGSize(width: s.width + 18, height: s.height + 10)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(direction: TransferDirection) {
        let received = direction == .received
        let tint: UIColor = received ? .historyReceivedTint : .historySentTint
        let glass = UIGlassEffect(style: .regular)
        glass.tintColor = received ? .historyReceivedGlass : .historySentGlass
        glassView.effect = glass
        // Diagonal call-direction arrows, matching the Phone app's recents list.
        let iconName = received ? "arrow.down.left" : "arrow.up.right"
        iconView.image = UIImage(systemName: iconName,
                                 withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold))
        iconView.tintColor = tint
        textLabel.text = received ? String(localized: "Received") : String(localized: "Sent")
        textLabel.textColor = tint
        invalidateIntrinsicContentSize()
    }

    private func setup() {
        glassView.cornerConfiguration = .capsule()
        glassView.frame = bounds
        glassView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(glassView)

        iconView.contentMode = .scaleAspectFit
        iconView.translatesAutoresizingMaskIntoConstraints = false

        textLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        textLabel.translatesAutoresizingMaskIntoConstraints = false

        let stack = UIStackView(arrangedSubviews: [iconView, textLabel])
        stack.axis = .horizontal
        stack.spacing = 4
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        // Above the glass, not in its content view (see `FileTypeLabel`).
        addSubview(stack)
        contentStack = stack

        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 13),
            iconView.heightAnchor.constraint(equalToConstant: 13),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 5),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -5),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 9),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -9),
        ])
    }
}
