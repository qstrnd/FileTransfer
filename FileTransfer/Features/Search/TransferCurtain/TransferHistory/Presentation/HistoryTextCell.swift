import UIKit

final class HistoryTextCell: HistoryBaseCell {

    var onSizeChange: (() -> Void)?

    private var isExpanded = false
    private var lastHiddenState = true
    private var isSizingPass = false

    // A UITextView (not UILabel) so the transferred text can be selected and
    // copied, like Messages/Mail — configured to look and size like a plain
    // label (no scrolling, no editing, no insets).
    /// Read from here, never from `bodyLabel.font`: after a link row (which
    /// starts with an image attachment) that can report another font, and a
    /// reused cell would size plain text wrongly.
    private static let bodyFont = UIFont.systemFont(ofSize: 15)

    private let bodyLabel: UITextView = {
        let tv = UITextView()
        tv.font = HistoryTextCell.bodyFont
        tv.textColor = .label
        tv.backgroundColor = .clear
        tv.isEditable = false
        tv.isSelectable = true
        tv.isScrollEnabled = false
        tv.textContainerInset = .zero
        tv.textContainer.lineFragmentPadding = 0
        tv.textContainer.maximumNumberOfLines = 2
        tv.textContainer.lineBreakMode = .byTruncatingTail
        tv.translatesAutoresizingMaskIntoConstraints = false
        return tv
    }()

    private lazy var moreButton: UIButton = {
        var config = UIButton.Configuration.plain()
        config.title = "more"
        config.baseForegroundColor = .systemBlue
        config.contentInsets = .zero
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attrs in
            var a = attrs
            a.font = UIFont.systemFont(ofSize: 14)
            return a
        }
        let b = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in
            self?.toggle()
        })
        b.translatesAutoresizingMaskIntoConstraints = false
        b.setContentHuggingPriority(.required, for: .horizontal)
        return b
    }()

    private let bubble: UIView = {
        let v = UIView()
        v.backgroundColor = .historyTextBubbleFill
        v.layer.cornerRadius = 16
        v.layer.cornerCurve = .continuous
        v.translatesAutoresizingMaskIntoConstraints = false
        return v
    }()

    private static let bubblePadding: CGFloat = 14
    private lazy var bodyWidth: NSLayoutConstraint = {
        let c = bodyLabel.widthAnchor.constraint(equalToConstant: 0)
        // Gives way while the cell doesn't have its real width yet.
        c.priority = UILayoutPriority(999)
        return c
    }()

    // UIStackView collapses hidden arranged subviews including their spacing.
    private let bodyStack: UIStackView = {
        let sv = UIStackView()
        sv.axis = .vertical
        sv.spacing = 2
        sv.alignment = .leading
        sv.translatesAutoresizingMaskIntoConstraints = false
        return sv
    }()

    // MARK: - Self-sizing

    override func preferredLayoutAttributesFitting(
        _ layoutAttributes: UICollectionViewLayoutAttributes
    ) -> UICollectionViewLayoutAttributes {
        // Force a full layout pass so bodyLabel.bounds.width is known before the
        // collection view queries our preferred size. isSizingPass suppresses the
        // onSizeChange → performBatchUpdates call that would fire from layoutSubviews
        // here, which would crash because the cell hasn't been returned yet.
        isSizingPass = true
        defer { isSizingPass = false }
        // Three times: the row only has its width after the first pass. The
        // second fits the bubble to the text and decides whether "more" shows,
        // and the third gives the text its height at that width.
        for _ in 0..<3 {
            setNeedsLayout()
            layoutIfNeeded()
        }
        return super.preferredLayoutAttributesFitting(layoutAttributes)
    }

    // MARK: - Init

    override init(frame: CGRect) {
        super.init(frame: frame)
        // Clip so text doesn't bleed outside the animating cell frame during expand/collapse.
        contentView.clipsToBounds = true
        setupContent()
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: - Configure

    override func configure(with record: TransferRecord) {
        super.configure(with: record)
        bodyLabel.attributedText = Self.body(for: record, font: Self.bodyFont)
        isExpanded = false
        setLineLimit(2)
        // Hide until layoutSubviews confirms overflow; stack collapses the button space.
        moreButton.isHidden = true
        lastHiddenState = true
        updateMoreButtonTitle()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let maxWidth = maxBodyWidth
        guard maxWidth > 0 else { return }
        let width = fittingBodyWidth(within: maxWidth)
        if bodyWidth.constant != width {
            bodyWidth.constant = width
            bodyLabel.invalidateIntrinsicContentSize()
        }
        guard !isExpanded else { return }
        let shouldHide = !textOverflows(bodyLabel.text ?? "", width: maxWidth)
        guard shouldHide != lastHiddenState else { return }
        lastHiddenState = shouldHide
        moreButton.isHidden = shouldHide
        // During preferredLayoutAttributesFitting the correct size is already
        // being computed; calling performBatchUpdates before the cell is returned
        // to the collection view would crash.
        guard !isSizingPass else { return }
        onSizeChange?()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        bodyLabel.text = nil
        isExpanded = false
        setLineLimit(2)
        moreButton.isHidden = true
        lastHiddenState = true
        onSizeChange = nil
    }

    // MARK: - Private

    /// The record's text, or for a link a link symbol and the address as a
    /// tappable link (tinted; long-press offers Open, Copy and Share). Only
    /// http(s) links get here, see `SharedLink`. Built as attributed text
    /// both ways, so a reused cell never keeps a previous link's attributes.
    private static func body(for record: TransferRecord, font: UIFont) -> NSAttributedString {
        let plain: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.label]
        guard let link = record.link else {
            return NSAttributedString(string: record.detail ?? "", attributes: plain)
        }
        let result = NSMutableAttributedString()
        let symbolConfig = UIImage.SymbolConfiguration(font: font, scale: .small)
        if let symbol = UIImage(systemName: "link", withConfiguration: symbolConfig)?
            .withTintColor(.tintColor, renderingMode: .alwaysOriginal) {
            result.append(NSAttributedString(attachment: NSTextAttachment(image: symbol)))
            result.append(NSAttributedString(string: " ", attributes: plain))
        }
        result.append(NSAttributedString(string: link.absoluteString, attributes: [.font: font, .link: link]))
        return result
    }

    private func setupContent() {
        bodyStack.addArrangedSubview(bodyLabel)
        bodyStack.addArrangedSubview(moreButton)
        bubble.addSubview(bodyStack)
        contentContainer.addSubview(bubble)

        NSLayoutConstraint.activate([
            bubble.topAnchor.constraint(equalTo: contentContainer.topAnchor),
            bubble.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            bubble.trailingAnchor.constraint(lessThanOrEqualTo: contentContainer.trailingAnchor),
            bubble.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor, constant: -14),

            bodyStack.topAnchor.constraint(equalTo: bubble.topAnchor, constant: 10),
            bodyStack.leadingAnchor.constraint(equalTo: bubble.leadingAnchor, constant: Self.bubblePadding),
            bodyStack.trailingAnchor.constraint(equalTo: bubble.trailingAnchor, constant: -Self.bubblePadding),
            bodyStack.bottomAnchor.constraint(equalTo: bubble.bottomAnchor, constant: -10),

            bodyLabel.widthAnchor.constraint(equalTo: bodyStack.widthAnchor),
            bodyWidth,
        ])
    }

    private func toggle() {
        isExpanded.toggle()
        let expanding = isExpanded
        // Apply state changes without animation so they don't get swept into
        // any ambient UIView.animate context. Only the cell height (via
        // performBatchUpdates in onSizeChange) should animate.
        UIView.performWithoutAnimation {
            setLineLimit(expanding ? 0 : 2)
            if !expanding {
                moreButton.isHidden = !textOverflows(bodyLabel.text ?? "", width: maxBodyWidth)
                lastHiddenState = moreButton.isHidden
            }
            updateMoreButtonTitle()
        }
        onSizeChange?()
    }

    private func setLineLimit(_ maxLines: Int) {
        bodyLabel.textContainer.maximumNumberOfLines = maxLines
        bodyLabel.textContainer.lineBreakMode = maxLines == 0 ? .byWordWrapping : .byTruncatingTail
        // Unlike UILabel.numberOfLines, mutating the text container doesn't
        // invalidate UITextView's cached intrinsic size on its own — without
        // this, toggling the line limit alone (i.e. not paired with a new
        // `text` assignment, which does invalidate) leaves the cell's height
        // stuck, so "more"/"less" never visibly expands or collapses it.
        bodyLabel.invalidateIntrinsicContentSize()
    }

    private func updateMoreButtonTitle() {
        var config = moreButton.configuration
        config?.title = isExpanded ? "less" : "more"
        moreButton.configuration = config
    }

    /// The text's width in a bubble as wide as the row.
    private var maxBodyWidth: CGFloat { contentContainer.bounds.width - 2 * Self.bubblePadding }

    /// As wide as the longest line, so a short message gets a short bubble. A
    /// text with "more" takes the whole row, so opening it doesn't change the
    /// bubble's width.
    private func fittingBodyWidth(within maxWidth: CGFloat) -> CGFloat {
        guard !textOverflows(bodyLabel.text ?? "", width: maxWidth) else { return maxWidth }
        let longestLine = bodyLabel.attributedText.boundingRect(
            with: CGSize(width: maxWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            context: nil
        ).width
        // A point to spare, so rounding never pushes a word onto a new line.
        return min(maxWidth, ceil(longestLine) + 1)
    }

    /// True when `text` needs more than 2 lines at `width`.
    private func textOverflows(_ text: String, width: CGFloat) -> Bool {
        guard !text.isEmpty else { return false }
        let font = Self.bodyFont
        let attrs: [NSAttributedString.Key: Any] = [.font: font]
        let twoLineH = font.lineHeight * 2 + font.leading + 2
        let fullH = (text as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attrs,
            context: nil
        ).height
        return fullH > twoLineH
    }
}
