import UIKit

/// Lays an ad out in one line of the banner: icon, "Ad" label and headline,
/// and the advertiser's button where there's room. UIKit, because Google
/// counts impressions and taps on the UIKit views that show each part.
public final class AdCardLayout {
    public let icon = UIImageView()
    public let headline = UILabel()
    public let callToAction = AdCallToActionLabel()
    private let badge = AdBadgeLabel()

    /// Below this the headline needs the button's room. Tapping anywhere on
    /// the ad does the same as the button.
    private static let widthForButton: CGFloat = 285

    /// - Parameter choices: Google's AdChoices mark, which has to stay visible.
    public init(in container: UIView, choices: UIView?) {
        icon.contentMode = .scaleAspectFill
        icon.layer.cornerRadius = 8
        icon.layer.cornerCurve = .continuous
        icon.clipsToBounds = true

        headline.font = .systemFont(ofSize: 13, weight: .medium)
        headline.textColor = .label
        headline.numberOfLines = 1
        headline.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let badgeRow = UIStackView(arrangedSubviews: [badge, UIView()])
        let text = UIStackView(arrangedSubviews: [badgeRow, headline])
        text.axis = .vertical
        text.spacing = 2

        let row = UIStackView(arrangedSubviews: [icon, text, callToAction])
        if let choices {
            row.addArrangedSubview(choices)
            NSLayoutConstraint.activate([
                choices.widthAnchor.constraint(equalToConstant: 16),
                choices.heightAnchor.constraint(equalToConstant: 16),
            ])
        }
        row.alignment = .center
        row.spacing = 8
        row.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(row)
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 34),
            icon.heightAnchor.constraint(equalToConstant: 34),
            row.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 14),
            row.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
            row.centerYAnchor.constraint(equalTo: container.centerYAnchor),
        ])
        // The network handles taps on the whole ad.
        callToAction.isUserInteractionEnabled = false
    }

    public func show(_ content: NativeAdContent, width: CGFloat) {
        headline.text = content.headline
        icon.image = content.icon.flatMap(UIImage.init(data:))
        icon.isHidden = icon.image == nil
        callToAction.text = content.callToAction
        callToAction.isHidden = content.callToAction == nil || width < Self.widthForButton
    }
}

/// Google asks for a clear "Ad" label of at least 15 points.
private final class AdBadgeLabel: UILabel {
    override init(frame: CGRect) {
        super.init(frame: frame)
        text = String(localized: "AD")
        font = .systemFont(ofSize: 10, weight: .bold)
        textColor = .secondaryLabel
        textAlignment = .center
        backgroundColor = .tertiarySystemFill
        layer.cornerRadius = 4
        layer.masksToBounds = true
        setContentHuggingPriority(.required, for: .horizontal)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: CGSize {
        let size = super.intrinsicContentSize
        return CGSize(width: max(size.width + 10, 20), height: max(size.height + 2, 15))
    }
}

/// The advertiser's button text ("Install") in a capsule.
public final class AdCallToActionLabel: UILabel {
    public override init(frame: CGRect) {
        super.init(frame: frame)
        font = .systemFont(ofSize: 12, weight: .semibold)
        textColor = .tintColor
        textAlignment = .center
        backgroundColor = .quaternarySystemFill
        layer.cornerCurve = .continuous
        layer.masksToBounds = true
        setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        setContentHuggingPriority(.required, for: .horizontal)
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    public override var intrinsicContentSize: CGSize {
        let size = super.intrinsicContentSize
        return CGSize(width: min(size.width + 20, 110), height: 28)
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
    }
}
