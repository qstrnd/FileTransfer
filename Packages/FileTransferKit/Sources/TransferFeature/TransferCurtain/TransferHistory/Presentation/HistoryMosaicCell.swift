import CoreUI
import Domain
import UIKit

/// A transfer of photos or documents, from a single one up.
final class HistoryMosaicCell: HistoryBaseCell {

    /// Called when an item is tapped. Argument is the index within `record.attachmentURLs`.
    var onItemTap: ((Int) -> Void)? {
        get { mosaic.onItemTap }
        set { mosaic.onItemTap = newValue }
    }

    func tileView(for index: Int) -> UIView? { mosaic.tileView(for: index) }
    func image(for index: Int) -> UIImage? { mosaic.image(for: index) }

    private let mosaic = HistoryMosaicView()
    /// What was sent: file names, or the number of photos.
    private let titleLabel = HistoryMosaicCell.makeMetaLabel()
    /// Apart from the title, so a long file name never cuts it off.
    private let sizeLabel = HistoryMosaicCell.makeMetaLabel()

    /// Its own view, so it sits between the two in right-to-left as well: a
    /// name or size in Latin letters would pull it to the wrong side.
    private let dotLabel = HistoryMosaicCell.makeMetaLabel()

    private static func makeMetaLabel() -> UILabel {
        let label = UILabel()
        label.font = .systemFont(ofSize: 12)
        label.textColor = .secondaryLabel
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupContent()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func shouldDisplayMoreButton() -> Bool { true }

    func configure(with record: TransferRecord, gate: any HistoryThumbnailGate) {
        super.configure(with: record)
        mosaic.show(record.attachmentURLs, as: record.type == .file ? .document : .photo, using: gate)
        titleLabel.text = Self.title(for: record)
        sizeLabel.text = record.fileBytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
        dotLabel.isHidden = sizeLabel.text == nil
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        mosaic.clear()
        titleLabel.text = nil
        sizeLabel.text = nil
        onItemTap = nil
    }

    static func title(for record: TransferRecord) -> String {
        let names = record.attachmentURLs.map(\.lastPathComponent)
        switch names.count {
        case 0:
            return record.detail ?? ""
        case 1:
            return names[0]
        case let count where record.type != .file:
            return String(localized: "\(count) photos")
        case 2:
            return names.formatted(.list(type: .and, width: .narrow))
        default:
            return String(localized: "\(names[0]) and \(names.count - 1) more")
        }
    }

    private func setupContent() {
        titleLabel.lineBreakMode = .byTruncatingMiddle
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        sizeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        dotLabel.text = "·"
        dotLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        [mosaic, titleLabel, dotLabel, sizeLabel].forEach(contentContainer.addSubview)

        let fullWidth = mosaic.widthAnchor.constraint(equalTo: contentContainer.widthAnchor)
        fullWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            mosaic.topAnchor.constraint(equalTo: contentContainer.topAnchor),
            mosaic.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            mosaic.trailingAnchor.constraint(lessThanOrEqualTo: contentContainer.trailingAnchor),
            mosaic.widthAnchor.constraint(lessThanOrEqualToConstant: MosaicLayout.maxWidth),
            fullWidth,

            // The ⋯ button (placed by the base cell) sets this line's height.
            overflowButton.topAnchor.constraint(equalTo: mosaic.bottomAnchor, constant: 6),
            titleLabel.centerYAnchor.constraint(equalTo: overflowButton.centerYAnchor),
            titleLabel.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            sizeLabel.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            dotLabel.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            dotLabel.leadingAnchor.constraint(equalTo: titleLabel.trailingAnchor, constant: 3),
            sizeLabel.leadingAnchor.constraint(equalTo: dotLabel.trailingAnchor, constant: 3),
            sizeLabel.trailingAnchor.constraint(lessThanOrEqualTo: overflowButton.leadingAnchor, constant: -8),
        ])
    }
}
