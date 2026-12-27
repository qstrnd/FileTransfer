import CoreUI
import Domain
import UIKit
import UniformTypeIdentifiers

/// Reusable document-preview tile used by the history mosaic and the
/// received-file alert. Shows an async thumbnail (via HistoryThumbnailGate)
/// with a glass rim, and the file type on a tinted glass label in the
/// bottom-leading corner.
final class DocumentCardView: UIView {

    // MARK: - Public

    let url: URL
    let index: Int
    var onTap: ((Int) -> Void)?
    /// Whether the file type label shows.
    var showsType: Bool {
        get { !badge.isHidden }
        set { badge.isHidden = !newValue }
    }
    private(set) var rim: PreviewRimView!

    // MARK: - Private

    private let imageView: UIImageView = {
        let iv = UIImageView()
        iv.contentMode = .scaleAspectFill
        iv.clipsToBounds = true
        iv.translatesAutoresizingMaskIntoConstraints = false
        return iv
    }()

    /// Large file-type glyph shown until (or instead of) a real thumbnail —
    /// files with nothing to render (archives, binaries, unknown data) get a
    /// recognisable icon on a tint of their badge colour, not a blank tile.
    private let placeholderIcon: UIImageView = {
        let iv = UIImageView()
        iv.contentMode = .scaleAspectFit
        iv.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 30, weight: .regular)
        iv.translatesAutoresizingMaskIntoConstraints = false
        return iv
    }()

    private let badge = FileTypeLabel()

    /// Dark-mode-only veil over the thumbnail so a bright document preview
    /// doesn't look glaringly out of place against the curtain's darker
    /// background. Sits above the image but below the badge, which stays
    /// fully legible. Passthrough (clear) in light mode.
    private let veil: UIView = {
        let v = UIView()
        v.isUserInteractionEnabled = false
        v.backgroundColor = .curtainDarkModeVeil
        v.translatesAutoresizingMaskIntoConstraints = false
        return v
    }()

    private var loadTask: Task<Void, Never>?

    /// See `init`. Kept so a new thumbnail can replace its proportions.
    private let showsPageTop: Bool
    private var pageProportions: NSLayoutConstraint?

    // MARK: - Init

    /// - Parameters:
    ///   - url: File whose extension drives the badge colour; thumbnail loaded on demand.
    ///   - index: Forwarded to `onTap`. Use the item's position in its parent list.
    ///   - cornerRadius: 14 (multi-item strip) or 16 (full-width card).
    ///   - showsPageTop: Crops a page taller than the card from its top, where the
    ///     title is, instead of from the middle.
    init(url: URL, index: Int = 0, cornerRadius: CGFloat = 14, showsPageTop: Bool = false) {
        self.url = url
        self.index = index
        self.showsPageTop = showsPageTop
        super.init(frame: .zero)
        setup(cornerRadius: cornerRadius)
        applyBadge()
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: - Thumbnail loading

    func load(using gate: any HistoryThumbnailGate) {
        let target = url
        loadTask?.cancel()
        loadTask = Task { @MainActor [weak self] in
            guard let data = await gate.thumbnail(for: target),
                  let img = UIImage(data: data) else { return }
            guard let self, self.url == target else { return }
            UIView.transition(with: self.imageView, duration: 0.2,
                              options: .transitionCrossDissolve) {
                self.show(img)
                self.placeholderIcon.isHidden = true
            }
        }
    }

    private func show(_ image: UIImage) {
        imageView.image = image
        guard showsPageTop, image.size.width > 0 else { return }
        pageProportions?.isActive = false
        pageProportions = imageView.heightAnchor.constraint(
            equalTo: imageView.widthAnchor, multiplier: image.size.height / image.size.width
        )
        // Gives way to filling the card when the page is wider than it.
        pageProportions?.priority = .defaultHigh
        pageProportions?.isActive = true
    }

    func cancelLoad() {
        loadTask?.cancel()
        loadTask = nil
    }

    // MARK: - Private setup

    private func setup(cornerRadius: CGFloat) {
        backgroundColor = .secondarySystemFill
        layer.cornerRadius = cornerRadius
        layer.cornerCurve = .continuous
        clipsToBounds = true
        translatesAutoresizingMaskIntoConstraints = false
        tag = index
        isUserInteractionEnabled = true
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(handleTap)))

        addSubview(placeholderIcon)
        addSubview(imageView)
        addSubview(veil)
        rim = PreviewRimView.cover(self, cornerRadius: cornerRadius)
        addSubview(badge)
        let iconCenter = placeholderIcon.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -8)
        iconCenter.priority = .defaultLow
        let iconTop = placeholderIcon.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 6)
        // Below required: the tile has no height until its row is laid out.
        iconTop.priority = UILayoutPriority(999)
        for axis in [NSLayoutConstraint.Axis.horizontal, .vertical] {
            placeholderIcon.setContentCompressionResistancePriority(UILayoutPriority(740), for: axis)
        }
        NSLayoutConstraint.activate([
            placeholderIcon.centerXAnchor.constraint(equalTo: centerXAnchor),
            iconCenter,
            iconTop,
            // In a small tile the icon moves up and shrinks, clear of the label.
            placeholderIcon.bottomAnchor.constraint(lessThanOrEqualTo: badge.topAnchor, constant: -2),
            placeholderIcon.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, multiplier: 0.5),
            placeholderIcon.heightAnchor.constraint(lessThanOrEqualTo: heightAnchor, multiplier: 0.5),
            imageView.topAnchor.constraint(equalTo: topAnchor),
            imageView.leadingAnchor.constraint(equalTo: leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: trailingAnchor),
            showsPageTop
                ? imageView.bottomAnchor.constraint(greaterThanOrEqualTo: bottomAnchor)
                : imageView.bottomAnchor.constraint(equalTo: bottomAnchor),
            veil.topAnchor.constraint(equalTo: topAnchor),
            veil.leadingAnchor.constraint(equalTo: leadingAnchor),
            veil.trailingAnchor.constraint(equalTo: trailingAnchor),
            veil.bottomAnchor.constraint(equalTo: bottomAnchor),
            badge.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            badge.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            badge.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8),
        ])
    }

    private func applyBadge() {
        let ext = url.fileType
        badge.configure(extension: ext)
        placeholderIcon.image = UIImage(systemName: Self.symbolName(forExtension: ext))
        placeholderIcon.tintColor = .fileTypeTint(for: ext)
        backgroundColor = .fileTypeWash(for: ext)
    }

    /// SF Symbol for a file extension, by what the file *is* (archive,
    /// audio, code, …) rather than by name, so unfamiliar extensions of a
    /// known kind still get a fitting icon. Unknown data falls back to a
    /// generic document.
    nonisolated static func symbolName(forExtension ext: String) -> String {
        if ext == .folderFileType { return "folder.fill" }
        let lower = ext.lowercased()
        guard !lower.isEmpty, let type = UTType(filenameExtension: lower) else { return "doc" }
        let rules: [(UTType, String)] = [
            (.pdf, "doc.richtext"),
            (.archive, "doc.zipper"),
            (.diskImage, "externaldrive"),
            (.audio, "waveform"),
            (.movie, "film"),
            (.image, "photo"),
            (.sourceCode, "chevron.left.forwardslash.chevron.right"),
            (.json, "curlybraces"),
            (.xml, "chevron.left.forwardslash.chevron.right"),
            (.spreadsheet, "tablecells"),
            (.presentation, "rectangle.on.rectangle"),
            (.database, "cylinder.split.1x2"),
            (.font, "textformat"),
            (.calendarEvent, "calendar"),
            (.vCard, "person.crop.rectangle"),
            (.threeDContent, "cube"),
            (.executable, "terminal"),
            (.application, "app.dashed"),
            (.text, "doc.text"),
            (.data, "doc"),
        ]
        return rules.first { type.conforms(to: $0.0) }?.1 ?? "doc"
    }

    @objc private func handleTap() { onTap?(index) }
}
