import Domain
import ImageIO
import UIKit
import UniformTypeIdentifiers

/// A photo that can be zoomed, or a video's picture, as one page of the viewer.
///
/// Unlike Quick Look, which draws in a process of its own and takes every
/// touch, this leaves taps to the viewer.
final class HistoryPicturePage: UIViewController {
    let index: Int
    private let url: URL
    private let isVideo: Bool
    private let firstImage: UIImage?
    private let gate: any HistoryThumbnailGate
    let picture = ZoomingPicture()
    private var loading: Task<Void, Never>?
    private var isDetailed = false
    private var playsFrames = false

    /// Whether a page can show it as well as Quick Look does. Not every image:
    /// an SVG has no pixels, and a TIFF can have several pages.
    static func canShow(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return ([.jpeg, .png, .gif, .heic, .heif, .webP, .bmp, .rawImage, .movie] as [UTType]).contains(where: type.conforms)
    }

    init(url: URL, index: Int, firstImage: UIImage?, gate: any HistoryThumbnailGate) {
        self.url = url
        self.index = index
        self.firstImage = firstImage
        self.gate = gate
        isVideo = UTType(filenameExtension: url.pathExtension)?.conforms(to: .movie) ?? false
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        picture.canZoom = !isVideo
        picture.image = firstImage
        picture.onZoom = { [weak self] in self?.loadDetails() }
        picture.imageView.isAccessibilityElement = true
        picture.imageView.accessibilityLabel = url.lastPathComponent
        picture.imageView.accessibilityTraits = .image
        view = picture
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        loading = Task { [weak self] in await self?.load() }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        picture.zoomOut(animated: false)
    }

    isolated deinit { loading?.cancel() }

    private func load() async {
        if picture.image == nil, let small = await gate.thumbnail(for: url).flatMap(UIImage.init(data:)), picture.image == nil {
            picture.image = small
        }
        guard !isVideo else { return }
        if hasFrames { return playFrames() }
        // The longer side of the largest iPhone, in pixels.
        if let image = await Self.image(at: url, upTo: 3000), !isDetailed { picture.image = image }
    }

    /// The photo's own pixels, only once they can be seen: they take a lot of
    /// memory, and the pages beside this one are loaded too.
    private func loadDetails() {
        guard !isDetailed, !isVideo, !playsFrames else { return }
        isDetailed = true
        Task { [weak self, url] in
            if let image = await Self.image(at: url, upTo: 6000) { self?.picture.image = image }
        }
    }

    private static func image(at url: URL, upTo side: CGFloat) async -> UIImage? {
        var configuration = UIImageReader.Configuration()
        configuration.preparesImagesForDisplay = true
        configuration.prefersHighDynamicRange = true
        configuration.preferredThumbnailSize = CGSize(width: side, height: side)
        return await UIImageReader(configuration: configuration).image(contentsOf: url)
    }

    // MARK: - Animated pictures

    private var hasFrames: Bool {
        guard let type = UTType(filenameExtension: url.pathExtension),
              [UTType.gif, .png, .webP].contains(type),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return false }
        return CGImageSourceGetCount(source) > 1
    }

    private func playFrames() {
        playsFrames = true
        // It calls back on the main queue, until it's told to stop.
        CGAnimateImageAtURLWithBlock(url as CFURL, nil) { [weak self] _, frame, stop in
            MainActor.assumeIsolated {
                guard let self else { return stop.pointee = true }
                self.picture.image = UIImage(cgImage: frame)
            }
        }
    }
}

/// A picture as large as fits the whole view, zoomed by pinching or a double tap.
final class ZoomingPicture: UIScrollView, UIScrollViewDelegate {
    let imageView = UIImageView()
    var canZoom = true
    var onTap: (() -> Void)?
    var onZoom: (() -> Void)?
    private var laidOut: (bounds: CGSize, image: CGSize) = (.zero, .zero)

    var image: UIImage? {
        get { imageView.image }
        set {
            imageView.image = newValue
            setNeedsLayout()
        }
    }

    var isZoomedIn: Bool { zoomScale > minimumZoomScale * 1.01 }

    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self
        contentInsetAdjustmentBehavior = .never
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        imageView.preferredImageDynamicRange = .high
        addSubview(imageView)
        let double = UITapGestureRecognizer(target: self, action: #selector(doubleTapped(_:)))
        double.numberOfTapsRequired = 2
        let single = UITapGestureRecognizer(target: self, action: #selector(tapped))
        single.require(toFail: double)
        addGestureRecognizer(double)
        addGestureRecognizer(single)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        fit()
        // Centered as long as it's smaller than the view.
        imageView.center = CGPoint(
            x: max(contentSize.width, bounds.width) / 2, y: max(contentSize.height, bounds.height) / 2)
    }

    /// A sharper version of the same picture keeps the zoom.
    private func fit() {
        guard let size = image?.size, size.width > 0, size.height > 0, bounds.width > 0, bounds.height > 0 else { return }
        let isSameShape = abs(size.width / size.height - laidOut.image.width / max(laidOut.image.height, 1)) < 0.02
        guard bounds.size != laidOut.bounds || !isSameShape else { return }
        laidOut = (bounds.size, size)
        zoomScale = 1
        let scale = min(bounds.width / size.width, bounds.height / size.height)
        let fitted = CGSize(width: size.width * scale, height: size.height * scale)
        imageView.bounds.size = fitted
        contentSize = fitted
        maximumZoomScale = canZoom ? max(5, 2 * fillScale(fitted)) : 1
    }

    private func fillScale(_ fitted: CGSize) -> CGFloat {
        max(bounds.width / fitted.width, bounds.height / fitted.height)
    }

    // MARK: - Zoom

    /// In at `point` of the picture, or back out.
    func toggleZoom(at point: CGPoint, animated: Bool = true) {
        guard canZoom, image != nil else { return }
        guard !isZoomedIn else { return zoomOut(animated: animated) }
        let scale = min(maximumZoomScale, max(2.5, fillScale(imageView.bounds.size)))
        let size = CGSize(width: bounds.width / scale, height: bounds.height / scale)
        zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height),
             animated: animated)
    }

    func zoomOut(animated: Bool) {
        if isZoomedIn { setZoomScale(minimumZoomScale, animated: animated) }
    }

    @objc private func doubleTapped(_ tap: UITapGestureRecognizer) { toggleZoom(at: tap.location(in: imageView)) }
    @objc private func tapped() { onTap?() }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { canZoom ? imageView : nil }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        setNeedsLayout()
        if isZoomedIn { onZoom?() }
    }
}
