import CoreUI
import Domain
import UIKit
import UniformTypeIdentifiers

/// One item of a transfer, small: a picture of it, or its file type's symbol.
final class HistoryViewerThumbnailCell: UICollectionViewCell {
    private let picture = UIView()
    private let symbol = UIImageView()
    private let imageView = UIImageView()
    private let nameLabel = UILabel()
    private var isDocument = false
    private var loadTask: Task<Void, Never>?
    /// Marks the item on screen.
    var isCurrent = false { didSet { showCurrent() } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        picture.layer.cornerRadius = 10
        picture.layer.cornerCurve = .continuous
        picture.clipsToBounds = true
        picture.addSubview(symbol)
        picture.addSubview(imageView)
        symbol.contentMode = .scaleAspectFit
        symbol.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .title3)
        imageView.contentMode = .scaleAspectFill
        symbol.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        nameLabel.font = .preferredFont(forTextStyle: .caption1)
        nameLabel.adjustsFontForContentSizeCategory = true
        nameLabel.textAlignment = .center
        nameLabel.lineBreakMode = .byTruncatingMiddle

        let stack = UIStackView(arrangedSubviews: [picture, nameLabel])
        stack.axis = .vertical
        stack.spacing = 4
        stack.frame = contentView.bounds
        stack.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        contentView.addSubview(stack)
        nameLabel.setContentHuggingPriority(.required, for: .vertical)
        nameLabel.setContentCompressionResistancePriority(.required, for: .vertical)

        isAccessibilityElement = true
        // The border is a CGColor, which doesn't follow the appearance by itself.
        NotificationCenter.default.addObserver(
            self, selector: #selector(showCurrent), name: UIApplication.willEnterForegroundNotification, object: nil)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (cell: Self, _) in cell.showCurrent() }
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(with url: URL, showsName: Bool, gate: any HistoryThumbnailGate) {
        let type = url.pathExtension.uppercased()
        isDocument = !(UTType(filenameExtension: url.pathExtension)?.conforms(to: .audiovisualContent) ?? false)
            && !(UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) ?? false)
        symbol.image = UIImage(systemName: DocumentCardView.symbolName(forExtension: type))
        symbol.tintColor = .fileTypeTint(for: type)
        picture.backgroundColor = .fileTypeWash(for: type)
        nameLabel.text = url.lastPathComponent
        nameLabel.isHidden = !showsName
        accessibilityLabel = url.lastPathComponent
        loadTask?.cancel()
        imageView.image = nil
        loadTask = Task { [weak self] in
            guard let data = await gate.thumbnail(for: url), !Task.isCancelled else { return }
            self?.imageView.image = UIImage(data: data)
            self?.setNeedsLayout()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        contentView.layoutIfNeeded()
        let size = imageView.image?.size ?? .zero
        // A tall page shows its top, where the title is.
        let isPage = isDocument && size.height * picture.bounds.width > size.width * picture.bounds.height
        imageView.frame = picture.bounds
        if isPage { imageView.frame.size.height = picture.bounds.width * size.height / size.width }
    }

    @objc private func showCurrent() {
        // The thin line keeps a white page apart from a white background.
        picture.layer.borderWidth = isCurrent ? 3 : 1 / traitCollection.displayScale
        picture.layer.borderColor = (isCurrent ? tintColor : .separator).resolvedColor(with: traitCollection).cgColor
        accessibilityTraits = isCurrent ? [.button, .selected] : .button
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        showCurrent()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        loadTask?.cancel()
        imageView.image = nil
    }
}
