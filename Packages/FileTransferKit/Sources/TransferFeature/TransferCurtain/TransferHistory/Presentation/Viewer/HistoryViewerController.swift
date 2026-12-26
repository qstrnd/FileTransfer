import AVKit
import CoreUI
import Domain
import QuickLook
import UIKit
import UniformTypeIdentifiers

/// One transfer's photos and documents, with all of them in a row of
/// thumbnails below the open one.
///
/// Photos and videos are pages of this app's own (`HistoryPicturePage`): a tap
/// hides everything around them, a double tap zooms.
///
/// A transfer with any other file is drawn by Quick Look, which knows nearly
/// every file type. It has to be one Quick Look for the whole transfer: it
/// takes every touch on the item (its process draws it), so only it can swipe
/// to the next one, and a tap or swipe there never reaches this controller.
final class HistoryViewerController: UIViewController {
    private static let rowHeight = HistoryViewerThumbnails.rowItemSize.height + 2 * HistoryViewerThumbnails.rowInset

    private let urls: [URL]
    private(set) var index: Int
    private let gate: any HistoryThumbnailGate
    private let saving: (any MediaSavingGate)?
    /// Off in scripted runs: another process's drawing is missing from snapshots.
    private let showsLivePreview: Bool

    /// The tapped tile's picture, so it's there while the viewer opens.
    private let firstImage: UIImage?

    /// Instead of Quick Look, when every item is a photo or a video.
    private var pager: UIPageViewController?
    private(set) var hidesControls = false

    private let preview = QLPreviewController()
    private var indexObservation: NSKeyValueObservation?
    /// The item's thumbnail, until Quick Look has started.
    let placeholder = UIImageView()
    /// Around it, because the bar fades what's under it only in a scroll view,
    /// and Quick Look's picture gets that fade too.
    private let placeholderScroll = UIScrollView()
    /// Instead of a thumbnail, for documents.
    private let spinner = UIActivityIndicatorView(style: .medium)
    private var startTask: Task<Void, Never>?
    /// Pictures of the videos and sounds, which Quick Look shows in their
    /// place: inside another screen its player has no controls.
    private var stills: [URL: URL] = [:]
    private var openPlayer: AVPlayer?
    private(set) lazy var playButton = makePlayButton()
    private let rowGlass = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let row: HistoryViewerThumbnails
    private let grid: HistoryViewerThumbnails
    private var hasCenteredRow = false

    private lazy var closeButton = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.close() })
    private lazy var gridButton: UIBarButtonItem = {
        let button = UIBarButtonItem(
            image: UIImage(systemName: "square.grid.2x2"),
            primaryAction: UIAction { [weak self] _ in self?.showGrid(true) })
        button.accessibilityLabel = String(localized: "View All Items")
        return button
    }()
    private lazy var shareButton: UIBarButtonItem = {
        let button = UIBarButtonItem(image: UIImage(systemName: "square.and.arrow.up"), menu: makeShareMenu())
        button.accessibilityLabel = String(localized: "Share")
        return button
    }()

    init(
        urls: [URL], index: Int, firstImage: UIImage? = nil, showsGrid: Bool = false, gate: any HistoryThumbnailGate,
        saving: (any MediaSavingGate)?, showsLivePreview: Bool = true
    ) {
        self.urls = urls
        self.index = index
        self.firstImage = firstImage
        self.gate = gate
        self.saving = saving
        self.showsLivePreview = showsLivePreview
        row = HistoryViewerThumbnails(urls: urls, current: index, arrangement: .row, gate: gate)
        grid = HistoryViewerThumbnails(urls: urls, current: index, arrangement: .grid, gate: gate)
        super.init(nibName: nil, bundle: nil)
        grid.isHidden = !showsGrid
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        addPlaceholder()
        view.addSubview(playButton)
        addRow()
        grid.backgroundColor = .systemBackground
        grid.alwaysBounceVertical = true
        fill(view, with: grid)
        for thumbnails in [row, grid] {
            thumbnails.onSelect = { [weak self] in self?.open($0) }
        }
        navigationItem.leftBarButtonItem = closeButton
        updateBar()
        if showsLivePreview, urls.allSatisfy(HistoryPicturePage.canShow) {
            addPager()
        } else {
            startTask = Task { [weak self] in await self?.start() }
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // Back from the player.
        guard let openPlayer else { return }
        self.openPlayer = nil
        openPlayer.pause()
        PlaybackSound.end()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        guard isBeingDismissed || navigationController?.isBeingDismissed == true else { return }
        startTask?.cancel()
        for still in stills.values { try? FileManager.default.removeItem(at: still) }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        layoutPlaceholder()
        playButton.center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        spinner.center = playButton.center
        guard !hasCenteredRow, row.bounds.width > 0 else { return }
        hasCenteredRow = true
        row.layoutIfNeeded()
        row.show(current: index, animated: false)
    }

    // MARK: - Views

    private func fill(_ container: UIView, with view: UIView) {
        view.frame = container.bounds
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.addSubview(view)
    }

    private func addPager() {
        let pager = UIPageViewController(
            transitionStyle: .scroll, navigationOrientation: .horizontal, options: [.interPageSpacing: 20])
        pager.dataSource = self
        pager.delegate = self
        pager.setViewControllers([page(index, firstImage: firstImage)], direction: .forward, animated: false)
        addChild(pager)
        pager.view.frame = view.bounds
        pager.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        placeholderScroll.isHidden = true
        view.insertSubview(pager.view, at: 0)
        pager.didMove(toParent: self)
        self.pager = pager
    }

    private func page(_ index: Int, firstImage: UIImage? = nil) -> HistoryPicturePage {
        let page = HistoryPicturePage(url: urls[index], index: index, firstImage: firstImage, gate: gate)
        page.picture.onTap = { [weak self] in self?.setHidesControls(!(self?.hidesControls ?? true)) }
        return page
    }

    private var openPage: HistoryPicturePage? { pager?.viewControllers?.first as? HistoryPicturePage }

    /// Then dragging moves the photo, and must not close the viewer.
    var isZoomedIn: Bool { openPage?.picture.isZoomedIn ?? false }

    /// Only the item, on black, until the next tap.
    func setHidesControls(_ hides: Bool, animated: Bool = true) {
        guard hides != hidesControls else { return }
        hidesControls = hides
        UIView.animate(withDuration: animated ? 0.25 : 0, delay: 0, options: .allowUserInteraction) {
            self.rowGlass.alpha = hides ? 0 : 1
            self.playButton.alpha = hides ? 0 : 1
            self.view.backgroundColor = hides ? .black : .systemBackground
            self.setNeedsStatusBarAppearanceUpdate()
        }
        navigationController?.setNavigationBarHidden(hides, animated: animated)
        setNeedsUpdateOfHomeIndicatorAutoHidden()
    }

    override var prefersStatusBarHidden: Bool { hidesControls }
    override var preferredStatusBarUpdateAnimation: UIStatusBarAnimation { .fade }
    override var prefersHomeIndicatorAutoHidden: Bool { hidesControls }

    private func addPreview() {
        // Before it's on screen, or it says there's nothing to preview.
        preview.dataSource = self
        preview.reloadData()
        preview.currentPreviewItemIndex = index
        addChild(preview)
        preview.view.frame = view.bounds
        preview.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.insertSubview(preview.view, at: 0)
        preview.didMove(toParent: self)
        indexObservation = preview.observe(\.currentPreviewItemIndex) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.previewMoved() }
        }
    }

    private func addRow() {
        guard urls.count > 1 else { return }
        rowGlass.cornerConfiguration = .corners(radius: .fixed(17))
        rowGlass.clipsToBounds = true
        rowGlass.translatesAutoresizingMaskIntoConstraints = false
        fill(rowGlass.contentView, with: row)
        view.addSubview(rowGlass)
        let fullWidth = rowGlass.widthAnchor.constraint(
            equalToConstant: HistoryViewerThumbnails.rowWidth(itemCount: urls.count))
        fullWidth.priority = .defaultHigh
        let safe = view.safeAreaLayoutGuide
        // Pages end above the thumbnails.
        preview.additionalSafeAreaInsets.bottom = Self.rowHeight + 16
        NSLayoutConstraint.activate([
            rowGlass.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            rowGlass.leadingAnchor.constraint(greaterThanOrEqualTo: safe.leadingAnchor, constant: 16),
            fullWidth,
            rowGlass.heightAnchor.constraint(equalToConstant: Self.rowHeight),
            rowGlass.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -8),
        ])
    }

    // MARK: - Until Quick Look has started

    private func addPlaceholder() {
        placeholderScroll.contentInsetAdjustmentBehavior = .never
        placeholderScroll.isUserInteractionEnabled = false
        fill(view, with: placeholderScroll)
        placeholderScroll.addSubview(placeholder)
        placeholderScroll.addSubview(spinner)
        if let firstImage { show(firstImage) }
    }

    private func start() async {
        if firstImage == nil { await showPlaceholder() }
        guard showsLivePreview, !Task.isCancelled else { return }
        await makeStills()
        guard !Task.isCancelled else { return }
        addPreview()
        // Quick Look says nothing when it's ready. Its view stays empty
        // until its process answers; the file follows shortly after.
        for _ in 0..<160 where preview.view.subviews.isEmpty {
            try? await Task.sleep(for: .milliseconds(50))
        }
        // A picture's thumbnail can stay longer: it looks the same.
        try? await Task.sleep(for: placeholder.image == nil ? .milliseconds(300) : .seconds(1))
        guard !Task.isCancelled else { return }
        UIView.animate(withDuration: 0.2) { self.placeholderScroll.alpha = 0 } completion: { _ in
            self.placeholderScroll.isHidden = true
        }
    }

    private func showPlaceholder() async {
        let shown = index
        placeholder.image = nil
        guard hasThumbnail(urls[shown]) else { return spinner.startAnimating() }
        spinner.stopAnimating()
        let image = await gate.thumbnail(for: urls[shown]).flatMap(UIImage.init(data:))
        guard shown == index, let image else { return }
        show(image)
    }

    private func show(_ image: UIImage) {
        placeholder.image = image
        layoutPlaceholder()
    }

    /// Whether the item's thumbnail stands in for it. Where a page starts
    /// depends on Quick Look's own controls, so a document appears only once
    /// it's ready.
    private func hasThumbnail(_ url: URL) -> Bool { isPicture(url) || isPlayable(url) }

    private func makeStills() async {
        for url in urls where isPlayable(url) {
            guard !Task.isCancelled, let picture = await gate.thumbnail(for: url) else { continue }
            let still = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).jpg")
            guard (try? picture.write(to: still)) != nil else { continue }
            stills[url] = still
        }
    }

    /// Exactly where Quick Look puts a picture, so nothing moves when it takes
    /// over: as large as fits the whole screen, bars included, and centered.
    private func layoutPlaceholder() {
        guard let size = placeholder.image?.size, size.width > 0, size.height > 0 else { return }
        placeholder.frame = AVMakeRect(aspectRatio: size, insideRect: view.bounds)
        placeholderScroll.contentSize = view.bounds.size
        // Then it waits like a document, and appears once, in place.
        placeholder.isHidden = showsLivePreview && isLongerThanScreen(size)
        if placeholder.isHidden { spinner.startAnimating() } else { spinner.stopAnimating() }
    }

    /// Quick Look centers a picture longer than the screen only sometimes.
    private func isLongerThanScreen(_ size: CGSize) -> Bool {
        // A screenshot from the same screen isn't: its shape is a little rounded.
        size.height * view.bounds.width > 1.01 * size.width * view.bounds.height
    }

    // MARK: - Videos and sound

    private func makePlayButton() -> UIButton {
        var configuration = UIButton.Configuration.glass()
        configuration.image = UIImage(systemName: "play.fill")
        configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 28)
        configuration.cornerStyle = .capsule
        let button = UIButton(configuration: configuration, primaryAction: UIAction { [weak self] _ in self?.play() })
        button.bounds.size = CGSize(width: 76, height: 76)
        button.accessibilityLabel = String(localized: "Play")
        return button
    }

    /// Opens the system's player, with its controls.
    private func play() {
        let player = AVPlayerViewController()
        player.player = AVPlayer(url: urls[index])
        openPlayer = player.player
        PlaybackSound.begin()
        present(player, animated: true) { player.player?.play() }
    }

    // MARK: - Moving between items

    func open(_ newIndex: Int) {
        showGrid(false)
        guard newIndex != index else { return }
        // Not there yet: it starts on the item that's current by then.
        if preview.parent != nil { preview.currentPreviewItemIndex = newIndex }
        pager?.setViewControllers([page(newIndex)], direction: .forward, animated: false)
        moved(to: newIndex)
    }

    private func previewMoved() {
        // -1 until its data source is read.
        guard urls.indices.contains(preview.currentPreviewItemIndex) else { return }
        moved(to: preview.currentPreviewItemIndex)
    }

    private func moved(to newIndex: Int) {
        guard newIndex != index else { return }
        index = newIndex
        if preview.parent != nil || pager != nil { placeholderScroll.isHidden = true } else { Task { await showPlaceholder() } }
        row.show(current: index, animated: true)
        grid.show(current: index, animated: false)
        updateBar()
    }

    func showGrid(_ shows: Bool) {
        guard grid.isHidden == shows else { return }
        UIView.transition(with: view, duration: 0.2, options: .transitionCrossDissolve) {
            self.grid.isHidden = !shows
        }
        updateBar()
    }

    private func updateBar() {
        let isGrid = !grid.isHidden
        playButton.isHidden = !isPlayable(urls[index])
        navigationItem.title = isGrid ? String(localized: "\(urls.count) items") : urls[index].lastPathComponent
        navigationItem.subtitle = isGrid || urls.count == 1 ? nil : String(localized: "\(index + 1) of \(urls.count)")
        shareButton.menu = makeShareMenu()
        navigationItem.rightBarButtonItems = isGrid ? [] : urls.count > 1 ? [shareButton, gridButton] : [shareButton]
    }

    private func close() {
        // From the grid, back to the item it was opened from.
        if !grid.isHidden, urls.count > 1 { showGrid(false) } else { dismiss(animated: true) }
    }

    override var keyCommands: [UIKeyCommand]? {
        [
            UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(closeKey)),
            UIKeyCommand(input: UIKeyCommand.inputLeftArrow, modifierFlags: [], action: #selector(arrowKey(_:))),
            UIKeyCommand(input: UIKeyCommand.inputRightArrow, modifierFlags: [], action: #selector(arrowKey(_:))),
        ]
    }

    override var canBecomeFirstResponder: Bool { true }

    @objc private func closeKey() { close() }

    @objc private func arrowKey(_ key: UIKeyCommand) {
        let isForward = (key.input == UIKeyCommand.inputRightArrow)
            == (view.effectiveUserInterfaceLayoutDirection == .leftToRight)
        let next = index + (isForward ? 1 : -1)
        if urls.indices.contains(next) { open(next) }
    }

    // MARK: - Share and save

    private func isPicture(_ url: URL) -> Bool {
        UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) ?? false
    }

    private func isVideo(_ url: URL) -> Bool {
        UTType(filenameExtension: url.pathExtension)?.conforms(to: .movie) ?? false
    }

    /// A video or a sound.
    private func isPlayable(_ url: URL) -> Bool {
        UTType(filenameExtension: url.pathExtension)?.conforms(to: .audiovisualContent) ?? false
    }

    private func makeShareMenu() -> UIMenu {
        let url = urls[index]
        var actions = [UIAction(title: String(localized: "Share"), image: UIImage(systemName: "square.and.arrow.up")) { [weak self] _ in
            self?.share(url)
        }]
        guard let saving else { return UIMenu(children: actions) }
        let item = ReceivedMediaItem(
            fileURL: url, isVideo: isVideo(url), livePhotoVideoURL: nil, fileName: url.lastPathComponent)
        if isPicture(url) || isVideo(url) {
            actions.append(UIAction(title: String(localized: "Save to Gallery"), image: UIImage(systemName: "photo.badge.arrow.down")) { [weak self] _ in
                Task { self?.showSaved(await saving.saveToGallery([item])) }
            })
        }
        actions.append(UIAction(title: String(localized: "Save to Files"), image: UIImage(systemName: "folder")) { _ in
            saving.saveToFiles([item])
        })
        return UIMenu(children: actions)
    }

    private func share(_ url: URL) {
        let activity = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        activity.popoverPresentationController?.barButtonItem = shareButton
        present(activity, animated: true)
    }

    /// The button shows the result for a moment.
    private func showSaved(_ isSaved: Bool) {
        shareButton.image = UIImage(systemName: isSaved ? "checkmark" : "exclamationmark.triangle")
        if isSaved { UIAccessibility.post(notification: .announcement, argument: String(localized: "Saved!")) }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            self?.shareButton.image = UIImage(systemName: "square.and.arrow.up")
        }
    }
}

// MARK: - QLPreviewControllerDataSource

extension HistoryViewerController: QLPreviewControllerDataSource {
    func numberOfPreviewItems(in controller: QLPreviewController) -> Int { urls.count }

    func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
        (stills[urls[index]] ?? urls[index]) as NSURL
    }
}

// MARK: - Pages of photos and videos

extension HistoryViewerController: UIPageViewControllerDataSource, UIPageViewControllerDelegate {
    func pageViewController(_ pager: UIPageViewController, viewControllerBefore page: UIViewController) -> UIViewController? {
        neighbor(of: page, by: -1)
    }

    func pageViewController(_ pager: UIPageViewController, viewControllerAfter page: UIViewController) -> UIViewController? {
        neighbor(of: page, by: 1)
    }

    private func neighbor(of current: UIViewController, by step: Int) -> UIViewController? {
        guard let next = (current as? HistoryPicturePage).map({ $0.index + step }), urls.indices.contains(next) else { return nil }
        return page(next)
    }

    func pageViewController(
        _ pager: UIPageViewController, didFinishAnimating finished: Bool,
        previousViewControllers: [UIViewController], transitionCompleted completed: Bool
    ) {
        if completed, let openPage { moved(to: openPage.index) }
    }
}

/// Lets the viewer hide the status bar and the home indicator.
final class HistoryViewerScreen: UINavigationController {
    override var childForStatusBarHidden: UIViewController? { topViewController }
    override var childForHomeIndicatorAutoHidden: UIViewController? { topViewController }
}
