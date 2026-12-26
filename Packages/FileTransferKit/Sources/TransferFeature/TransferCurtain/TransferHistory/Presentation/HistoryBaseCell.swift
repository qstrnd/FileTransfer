import Domain
import UIKit

/// Base cell for all history rows.
/// Avatar cluster (44×44) on the leading side; beside it a line with the badge
/// and the time, and the content below that line, so nothing covers it.
/// Subclasses add their content views to `contentContainer`.
class HistoryBaseCell: UICollectionViewCell {

    // MARK: - Header views (rendered above content in Z-order)

    /// 44×44 cluster of overlapping peer-emoji circles.
    let avatarContainer = HistoryPeerBubbleClusterView()

    let statusBadge: HistoryStatusBadge = {
        let b = HistoryStatusBadge()
        // In a narrow column the time gets shorter, not the badge.
        b.setContentCompressionResistancePriority(.required, for: .horizontal)
        b.translatesAutoresizingMaskIntoConstraints = false
        return b
    }()

    let timeLabel: UILabel = {
        let l = UILabel()
        l.font = .systemFont(ofSize: 12)
        l.textColor = .secondaryLabel
        l.setContentHuggingPriority(.required, for: .horizontal)
        l.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        l.translatesAutoresizingMaskIntoConstraints = false
        return l
    }()

    /// ⋯ overflow button at the cell's bottom-right corner. Owned and positioned
    /// here so its placement is defined once; individual cells opt in by
    /// overriding `shouldDisplayMoreButton()`. The data source attaches its menu.
    /// (Named `overflowButton` to avoid colliding with `HistoryTextCell`'s own
    /// "more" text-expand button.)
    let overflowButton = HistoryMoreButton()

    /// The button's distance from the bottom of the content.
    private(set) lazy var overflowBottom = overflowButton.bottomAnchor.constraint(
        equalTo: contentContainer.bottomAnchor, constant: -6
    )

    /// Whether this cell shows the ⋯ more-button. Off by default; text and
    /// media/document cells override to return `true`.
    func shouldDisplayMoreButton() -> Bool { false }

    // MARK: - Content area for subclasses

    /// Below the badge and time, from the avatar cluster to the trailing edge.
    /// Subclasses add their views here pinned to this container's edges.
    let contentContainer: UIView = {
        let v = UIView()
        v.translatesAutoresizingMaskIntoConstraints = false
        return v
    }()

    // MARK: - Separator

    let separator: UIView = {
        let v = UIView()
        v.backgroundColor = .separator
        v.translatesAutoresizingMaskIntoConstraints = false
        return v
    }()

    // MARK: - Init

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupBase()
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: - Configure

    func configure(with record: TransferRecord) {
        avatarContainer.configure(peers: record.peers)
        statusBadge.configure(direction: record.direction)
        // "Now" for the first minute: the label isn't updated as time passes, so
        // a count of seconds is wrong as soon as it's read.
        let isRecent = abs(record.date.timeIntervalSinceNow) < 60
        timeLabel.text = (isRecent ? .now : record.date).formatted(.relative(presentation: .named))
    }

    // MARK: - Reuse

    override func prepareForReuse() {
        super.prepareForReuse()
        avatarContainer.reset()
        timeLabel.text = nil
        overflowButton.menu = nil
    }

    // MARK: - Base layout

    private func setupBase() {
        contentView.addSubview(contentContainer)
        contentView.addSubview(separator)

        contentView.addSubview(statusBadge)
        contentView.addSubview(timeLabel)
        contentView.addSubview(avatarContainer)
        // Added last so it draws above the content; hidden unless the subclass opts in.
        contentView.addSubview(overflowButton)
        overflowButton.isHidden = !shouldDisplayMoreButton()

        NSLayoutConstraint.activate([
            // Avatar cluster: 44×44, top-left
            avatarContainer.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 14),
            avatarContainer.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            avatarContainer.widthAnchor.constraint(equalToConstant: 44),
            avatarContainer.heightAnchor.constraint(equalToConstant: 44),

            // Badge and time: one line above the content
            statusBadge.topAnchor.constraint(equalTo: avatarContainer.topAnchor),
            statusBadge.leadingAnchor.constraint(equalTo: avatarContainer.trailingAnchor, constant: 12),
            timeLabel.centerYAnchor.constraint(equalTo: statusBadge.centerYAnchor),
            timeLabel.leadingAnchor.constraint(greaterThanOrEqualTo: statusBadge.trailingAnchor, constant: 8),
            timeLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),

            contentContainer.topAnchor.constraint(equalTo: statusBadge.bottomAnchor, constant: 8),
            contentContainer.leadingAnchor.constraint(equalTo: statusBadge.leadingAnchor),
            contentContainer.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            contentContainer.bottomAnchor.constraint(equalTo: separator.topAnchor),

            // Separator: hairline at cell bottom
            separator.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            separator.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            separator.heightAnchor.constraint(equalToConstant: 0.5),

            // Overflow button: trailing edge, in the meta row below the content
            // (subclasses leave a gap between their content and the meta label so
            // the button never overlaps the image/document).
            overflowButton.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            overflowBottom,
        ])

        // Ensure the cell is always tall enough to show the full avatar cluster.
        contentView.heightAnchor.constraint(greaterThanOrEqualToConstant: 72).isActive = true
    }
}
