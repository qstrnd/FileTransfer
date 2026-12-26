import CoreUI
import Domain
import UIKit
import UniformTypeIdentifiers

/// The pictures of one transfer, photos or documents, arranged by
/// `MosaicLayout`. Used by the history and by the received alerts.
final class HistoryMosaicView: UIView {

    enum ContentKind { case photo, document }

    private static let outerRadius: CGFloat = 16
    private static let innerRadius: CGFloat = 4

    /// Called with the tapped item's index. "+N" passes the first hidden one.
    var onItemTap: ((Int) -> Void)?

    private struct Tile {
        let view: UIView
        let rim: PreviewRimView
    }

    private var tiles: [Tile] = []
    private var documentCards: [DocumentCardView] = []
    private var loadTasks: [Task<Void, Never>] = []
    private var layout = MosaicLayout(itemCount: 0)
    private var heightConstraint: NSLayoutConstraint?

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        layer.cornerRadius = Self.outerRadius
        layer.cornerCurve = .continuous
        clipsToBounds = true
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: - Content

    /// - Parameter livePhotos: indices of Live Photos, which their files don't
    ///   tell. The history doesn't record them.
    func show(_ urls: [URL], as kind: ContentKind, livePhotos: Set<Int> = [], using gate: any HistoryThumbnailGate) {
        clear()
        layout = MosaicLayout(itemCount: urls.count)
        for (index, url) in urls.prefix(layout.tileCount).enumerated() {
            let hidden = index == layout.tileCount - 1 ? layout.hiddenCount : 0
            let tile = switch kind {
            case .photo:    makePhotoTile(url, index: index, gate: gate)
            case .document: makeDocumentTile(url, index: index, showsType: hidden == 0, gate: gate)
            }
            tile.view.isAccessibilityElement = true
            tile.view.accessibilityTraits = .button
            tile.view.accessibilityLabel = hidden > 0
                ? String(localized: "Show all, \(hidden) more")
                : url.lastPathComponent
            if hidden > 0 {
                addHiddenCount(hidden, to: tile.view)
            } else if kind == .photo {
                if Self.isVideo(url) { addMark("play.fill", to: tile.view) }
                if livePhotos.contains(index) { addMark("livephoto", to: tile.view) }
            }
            // Placed by `layoutSubviews`.
            tile.view.translatesAutoresizingMaskIntoConstraints = true
            addSubview(tile.view)
            tiles.append(tile)
        }
        heightConstraint?.isActive = false
        heightConstraint = heightAnchor.constraint(equalTo: widthAnchor, multiplier: layout.heightRatio)
        // Below required: the list first proposes an estimated row height.
        heightConstraint?.priority = UILayoutPriority(999)
        heightConstraint?.isActive = true
        setNeedsLayout()
    }

    func clear() {
        loadTasks.forEach { $0.cancel() }
        loadTasks = []
        documentCards.forEach { $0.cancelLoad() }
        documentCards = []
        tiles.forEach { $0.view.removeFromSuperview() }
        tiles = []
    }

    /// Where item `index` shows; hidden items are behind the last tile.
    func tileView(for index: Int) -> UIView? {
        tiles.indices.contains(index) ? tiles[index].view : tiles.last?.view
    }

    /// Item `index`'s picture, if it's a photo that has loaded.
    func image(for index: Int) -> UIImage? {
        tiles.indices.contains(index) ? (tiles[index].view as? UIImageView)?.image : nil
    }

    // MARK: - Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        let mirrored = effectiveUserInterfaceLayoutDirection == .rightToLeft
        for (tile, frame) in zip(tiles, layout.frames(in: bounds.size, mirrored: mirrored)) {
            tile.view.frame = frame
            tile.rim.radii = rimRadii(for: frame)
        }
    }

    /// A tile's rim follows the mosaic's rounded corner where it fills one.
    private func rimRadii(for frame: CGRect) -> PreviewRimView.Radii {
        let left = frame.minX < 1, right = frame.maxX > bounds.width - 1
        let top = frame.minY < 1, bottom = frame.maxY > bounds.height - 1
        func radius(_ isOuter: Bool) -> CGFloat { isOuter ? Self.outerRadius : Self.innerRadius }
        return PreviewRimView.Radii(
            topLeft: radius(top && left), topRight: radius(top && right),
            bottomRight: radius(bottom && right), bottomLeft: radius(bottom && left)
        )
    }

    // MARK: - Tiles

    private func makePhotoTile(_ url: URL, index: Int, gate: any HistoryThumbnailGate) -> Tile {
        let imageView = UIImageView()
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.backgroundColor = .secondarySystemFill
        imageView.layer.cornerRadius = Self.innerRadius
        imageView.layer.cornerCurve = .continuous
        imageView.isUserInteractionEnabled = true
        imageView.tag = index
        imageView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(didTapPhoto(_:))))
        cover(imageView, with: .curtainDarkModeVeil)
        loadTasks.append(Task { @MainActor [weak imageView] in
            guard let data = await gate.thumbnail(for: url), let image = UIImage(data: data),
                  !Task.isCancelled, let imageView else { return }
            UIView.transition(with: imageView, duration: 0.2, options: .transitionCrossDissolve) {
                imageView.image = image
            }
        })
        return Tile(view: imageView, rim: PreviewRimView.cover(imageView, cornerRadius: Self.innerRadius))
    }

    private func makeDocumentTile(
        _ url: URL, index: Int, showsType: Bool, gate: any HistoryThumbnailGate
    ) -> Tile {
        let card = DocumentCardView(url: url, index: index, cornerRadius: Self.innerRadius, showsPageTop: true)
        card.showsType = showsType
        card.onTap = { [weak self] index in self?.onItemTap?(index) }
        card.load(using: gate)
        documentCards.append(card)
        return Tile(view: card, rim: card.rim)
    }

    /// "+N" over the dimmed last item. A tap opens the first hidden item.
    private func addHiddenCount(_ count: Int, to tile: UIView) {
        let dim = cover(tile, with: .historyHiddenCountDim)
        let label = UILabel()
        label.text = "+\(count)"
        label.font = .systemFont(ofSize: 20, weight: .semibold)
        label.textColor = .historyHiddenCountText
        label.translatesAutoresizingMaskIntoConstraints = false
        dim.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: dim.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: dim.centerYAnchor),
        ])
    }

    private static func isVideo(_ url: URL) -> Bool {
        UTType(filenameExtension: url.pathExtension)?.conforms(to: .movie) ?? false
    }

    /// A video or Live Photo looks like any photo without it.
    private func addMark(_ symbol: String, to tile: UIView) {
        let configuration = UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        let icon = UIImageView(image: UIImage(systemName: symbol, withConfiguration: configuration))
        icon.tintColor = .historyHiddenCountText
        icon.contentMode = .center
        icon.backgroundColor = .historyHiddenCountDim
        icon.layer.cornerRadius = 12
        icon.clipsToBounds = true
        icon.translatesAutoresizingMaskIntoConstraints = false
        tile.addSubview(icon)
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: tile.leadingAnchor, constant: 8),
            icon.bottomAnchor.constraint(equalTo: tile.bottomAnchor, constant: -8),
            icon.widthAnchor.constraint(equalToConstant: 24),
            icon.heightAnchor.constraint(equalToConstant: 24),
        ])
    }

    @discardableResult
    private func cover(_ view: UIView, with color: UIColor) -> UIView {
        let overlay = UIView(frame: view.bounds)
        overlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        overlay.isUserInteractionEnabled = false
        overlay.backgroundColor = color
        view.addSubview(overlay)
        return overlay
    }

    @objc private func didTapPhoto(_ sender: UITapGestureRecognizer) {
        guard let view = sender.view else { return }
        UIView.animate(withDuration: 0.1, animations: { view.alpha = 0.65 },
                       completion: { _ in UIView.animate(withDuration: 0.12) { view.alpha = 1.0 } })
        onItemTap?(view.tag)
    }
}
