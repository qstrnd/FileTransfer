import UIKit

/// Fades its content out at the left and right edges. Uses an alpha mask, so
/// it works over the glass sheet as well as over an opaque one.
private final class EdgeFadeView: UIView {
    private let fadeWidth: CGFloat
    private let fade = CAGradientLayer()

    init(fadeWidth: CGFloat) {
        self.fadeWidth = fadeWidth
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        // Only the alpha counts in a mask, so these need no dark variants.
        fade.colors = [UIColor.clear, .black, .black, .clear].map(\.cgColor)
        fade.startPoint = CGPoint(x: 0, y: 0.5)
        fade.endPoint = CGPoint(x: 1, y: 0.5)
        layer.mask = fade
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0 else { return }
        let edge = NSNumber(value: Double(min(0.5, fadeWidth / bounds.width)))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fade.frame = bounds
        fade.locations = [0, edge, NSNumber(value: 1 - edge.doubleValue), 1]
        CATransaction.commit()
    }
}

/// Multi-item horizontal strip cell — supports both photo thumbnails and document cards.
final class HistoryMultiItemCell: HistoryBaseCell {

    enum ContentKind { case photo, document }

    private static let fixedItemSize: CGFloat = 120
    /// Thumbnails built per row. Rows are reused while scrolling, so building
    /// every item of a 200-photo transfer would stall the list; the rest are
    /// one tap away behind the trailing "show all" tile.
    static let maxItems = 10
    // Insets of the strip from the cell's edges, applied in `layoutSubviews`.
    // leading:  16 (cell leading) + 44 (avatar) + 12 (gap)  = 72 pt
    // trailing: 16 (cell trailing) + 90 (badge/time column) = 106 pt
    private static let scrollLeadingInset:  CGFloat = 72
    private static let scrollTrailingInset: CGFloat = 106
    private static let itemSpacing:      CGFloat = 4
    private static let edgeFadeWidth: CGFloat = 32
    private static let itemCornerRadius: CGFloat = 14

    /// Called when an item is tapped. Argument is the index within `record.attachmentURLs`.
    var onItemTap: ((Int) -> Void)?

    private var contentKind: ContentKind = .photo
    private var photoLoadTasks: [Task<Void, Never>] = []
    private var documentCards:  [DocumentCardView] = []
    private var currentURLs: [URL] = []
    private var imageViews:  [UIImageView] = []   // photo image views only

    private let stripFade = EdgeFadeView(fadeWidth: HistoryMultiItemCell.edgeFadeWidth)

    private let scrollView: UIScrollView = {
        let sv = UIScrollView()
        sv.showsHorizontalScrollIndicator = false
        sv.showsVerticalScrollIndicator = false
        sv.clipsToBounds = true
        sv.alwaysBounceHorizontal = true
        sv.translatesAutoresizingMaskIntoConstraints = false
        return sv
    }()

    private let thumbsStack: UIStackView = {
        let sv = UIStackView()
        sv.axis = .horizontal
        sv.spacing = 4
        sv.alignment = .fill
        sv.translatesAutoresizingMaskIntoConstraints = false
        return sv
    }()

    private let metaLabel: UILabel = {
        let l = UILabel()
        l.font = .systemFont(ofSize: 12)
        l.textColor = .secondaryLabel
        l.translatesAutoresizingMaskIntoConstraints = false
        return l
    }()

    // MARK: - Init

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupContent()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func shouldDisplayMoreButton() -> Bool { true }

    // MARK: - Configure

    func configure(with record: TransferRecord, gate: any HistoryThumbnailGate) {
        super.configure(with: record)
        cancelLoad()
        clearItems()

        contentKind = record.type == .file ? .document : .photo

        let allURLs = record.attachmentURLs
        let urls = Array(allURLs.prefix(Self.maxItems))
        currentURLs = urls
        // The real total, not the number of thumbnails shown.
        metaLabel.text = metaText(for: record, count: allURLs.count)

        let twoItems = urls.count == 2
        // Two items fit beside the time; a longer strip scrolls under it.
        showsGlassBehindTime = !twoItems

        for (idx, url) in urls.enumerated() {
            let itemView: UIView
            switch contentKind {
            case .photo:
                let (view, iv) = makePhotoView(index: idx)
                itemView = view
                imageViews.append(iv)
                photoLoadTasks.append(Task { @MainActor [weak self] in
                    guard let data = await gate.thumbnail(for: url),
                          let img = UIImage(data: data) else { return }
                    guard self?.currentURLs.indices.contains(idx) == true,
                          self?.currentURLs[idx] == url else { return }
                    UIView.transition(with: iv, duration: 0.2,
                                      options: .transitionCrossDissolve) { iv.image = img }
                })
            case .document:
                let card = DocumentCardView(url: url, index: idx, cornerRadius: Self.itemCornerRadius)
                card.onTap = { [weak self] i in self?.onItemTap?(i) }
                documentCards.append(card)
                itemView = card
                card.load(using: gate)
            }

            // For exactly 2 items, size each so both fit the visible strip without scrolling.
            let widthConstraint: NSLayoutConstraint
            if twoItems {
                let c = -(Self.scrollLeadingInset + Self.scrollTrailingInset + Self.itemSpacing) / 2
                widthConstraint = NSLayoutConstraint(
                    item: itemView, attribute: .width,
                    relatedBy: .equal,
                    toItem: scrollView.frameLayoutGuide, attribute: .width,
                    multiplier: 0.5, constant: c
                )
            } else {
                widthConstraint = itemView.widthAnchor.constraint(equalToConstant: Self.fixedItemSize)
            }
            thumbsStack.addArrangedSubview(itemView)
            widthConstraint.isActive = true
        }

        let hiddenCount = allURLs.count - urls.count
        if hiddenCount > 0 {
            let tile = makeShowAllTile(hiddenCount: hiddenCount, firstHiddenIndex: urls.count)
            thumbsStack.addArrangedSubview(tile)
            tile.widthAnchor.constraint(equalToConstant: Self.fixedItemSize).isActive = true
        }
    }

    /// Trailing tile for transfers with more items than `maxItems`: "+N" over a
    /// grid glyph. Opens the preview at the first item not shown in the strip;
    /// QuickLook's own grid then gives access to all of them.
    private func makeShowAllTile(hiddenCount: Int, firstHiddenIndex: Int) -> UIView {
        let tile = UIControl()
        tile.backgroundColor = .secondarySystemFill
        tile.layer.cornerRadius = Self.itemCornerRadius
        tile.layer.cornerCurve = .continuous
        tile.tag = firstHiddenIndex
        tile.translatesAutoresizingMaskIntoConstraints = false
        tile.accessibilityLabel = String(localized: "Show all, \(hiddenCount) more")
        tile.accessibilityTraits = .button
        tile.isAccessibilityElement = true

        let icon = UIImageView(image: UIImage(systemName: "square.grid.2x2.fill"))
        icon.tintColor = .secondaryLabel
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 22, weight: .semibold)
        let count = UILabel()
        count.text = "+\(hiddenCount)"
        count.font = .systemFont(ofSize: 17, weight: .semibold)
        count.textColor = .label
        let caption = UILabel()
        caption.text = String(localized: "Show all")
        caption.font = .systemFont(ofSize: 12)
        caption.textColor = .secondaryLabel

        let stack = UIStackView(arrangedSubviews: [icon, count, caption])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 4
        stack.isUserInteractionEnabled = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        tile.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: tile.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: tile.centerYAnchor),
        ])
        tile.addTarget(self, action: #selector(didTapShowAll(_:)), for: .touchUpInside)
        return tile
    }

    @objc private func didTapShowAll(_ sender: UIControl) {
        onItemTap?(sender.tag)
    }

    /// Set when the strip shows new items, so the next layout scrolls it to
    /// its first item instead of keeping the previous row's offset.
    private var needsScrollToFirstItem = true

    // UIScrollView isn't mirrored for right-to-left languages: its insets are
    // left/right and its offset starts at the left end. The items run from the
    // leading edge, so in RTL both insets swap and the strip starts scrolled
    // to its right end, where the first item is. Because the offset counts
    // from the left, a width change (rotation, window resize) in RTL must
    // keep the strip's distance from its right end, not its left offset.
    override func layoutSubviews() {
        let oldBoundsWidth = scrollView.bounds.width
        let oldContentWidth = scrollView.contentSize.width
        super.layoutSubviews()
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
        let left = rtl ? Self.scrollTrailingInset : Self.scrollLeadingInset
        let right = rtl ? Self.scrollLeadingInset : Self.scrollTrailingInset
        if scrollView.contentInset.left != left || scrollView.contentInset.right != right {
            scrollView.contentInset = UIEdgeInsets(top: 0, left: left, bottom: 0, right: right)
            needsScrollToFirstItem = true
        }
        scrollView.layoutIfNeeded()
        guard scrollView.contentSize.width > 0 else { return }
        let rightEndX = Self.rightEndOffset(content: scrollView.contentSize.width,
                                            bounds: scrollView.bounds.width, left: left, right: right)
        if needsScrollToFirstItem {
            needsScrollToFirstItem = false
            scrollView.contentOffset = CGPoint(x: rtl ? rightEndX : -left, y: 0)
        } else if rtl, oldContentWidth > 0,
                  oldBoundsWidth != scrollView.bounds.width || oldContentWidth != scrollView.contentSize.width {
            let oldRightEndX = Self.rightEndOffset(content: oldContentWidth, bounds: oldBoundsWidth,
                                                   left: left, right: right)
            let distanceFromRightEnd = oldRightEndX - scrollView.contentOffset.x
            scrollView.contentOffset = CGPoint(x: max(-left, rightEndX - distanceFromRightEnd), y: 0)
        }
    }

    /// The offset that shows the strip's right end.
    private static func rightEndOffset(content: CGFloat, bounds: CGFloat, left: CGFloat, right: CGFloat) -> CGFloat {
        max(-left, content - bounds + right)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        needsScrollToFirstItem = true
        cancelLoad()
        clearItems()
        currentURLs = []
        metaLabel.text = nil
        onItemTap = nil
    }

    // MARK: - Tap (photos only — DocumentCardView handles its own tap)

    @objc private func didTapPhoto(_ sender: UITapGestureRecognizer) {
        guard let v = sender.view else { return }
        UIView.animate(withDuration: 0.1, animations: { v.alpha = 0.65 },
                       completion: { _ in UIView.animate(withDuration: 0.12) { v.alpha = 1.0 } })
        onItemTap?(v.tag)
    }

    // MARK: - Layout setup

    private func setupContent() {
        scrollView.addSubview(thumbsStack)
        stripFade.addSubview(scrollView)
        contentView.insertSubview(stripFade, belowSubview: avatarContainer)
        contentContainer.addSubview(metaLabel)

        NSLayoutConstraint.activate([
            // Top edge aligned to the mid-height of the Sent/Received badge.
            stripFade.topAnchor.constraint(equalTo: statusBadge.centerYAnchor),
            stripFade.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            stripFade.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            stripFade.heightAnchor.constraint(equalToConstant: Self.fixedItemSize),

            scrollView.topAnchor.constraint(equalTo: stripFade.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: stripFade.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: stripFade.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: stripFade.trailingAnchor),

            thumbsStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            thumbsStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            thumbsStack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            thumbsStack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            thumbsStack.heightAnchor.constraint(equalTo: scrollView.frameLayoutGuide.heightAnchor),

            // Gap leaves room for the overflow button in the meta row.
            metaLabel.topAnchor.constraint(equalTo: scrollView.bottomAnchor, constant: 12),
            metaLabel.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            metaLabel.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
            metaLabel.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor, constant: -10),
        ])
    }

    // MARK: - Photo view factory

    private func makePhotoView(index: Int) -> (UIView, UIImageView) {
        let iv = UIImageView()
        iv.contentMode = .scaleAspectFill
        iv.clipsToBounds = true
        iv.backgroundColor = .secondarySystemFill
        iv.layer.cornerRadius = Self.itemCornerRadius
        iv.layer.cornerCurve = .continuous
        iv.translatesAutoresizingMaskIntoConstraints = false
        iv.isUserInteractionEnabled = true
        iv.tag = index
        iv.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(didTapPhoto(_:))))
        addVeil(to: iv)
        PreviewRimView.cover(iv, cornerRadius: Self.itemCornerRadius)
        return (iv, iv)
    }

    // MARK: - Helpers

    /// Dark-mode-only veil so a bright photo doesn't look glaringly out of
    /// place against the curtain's darker background. Passthrough in light mode.
    /// (DocumentCardView applies its own equivalent veil for the .document kind.)
    private func addVeil(to view: UIView) {
        let veil = UIView()
        veil.isUserInteractionEnabled = false
        veil.backgroundColor = .curtainDarkModeVeil
        veil.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(veil)
        NSLayoutConstraint.activate([
            veil.topAnchor.constraint(equalTo: view.topAnchor),
            veil.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            veil.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            veil.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
    }

    private func cancelLoad() {
        photoLoadTasks.forEach { $0.cancel() }
        photoLoadTasks = []
        documentCards.forEach { $0.cancelLoad() }
    }

    private func clearItems() {
        thumbsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        imageViews = []
        documentCards = []
    }

    private func metaText(for record: TransferRecord, count: Int) -> String {
        let countStr = switch contentKind {
        case .photo:    String(localized: "\(count) photos")
        case .document: String(localized: "\(count) files")
        }
        guard let bytes = record.fileBytes else { return countStr }
        return "\(countStr) · \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))"
    }
}
