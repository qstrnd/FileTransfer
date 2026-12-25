import QuickLook
import SwiftUI
import UIKit

// Passes touches through to underlying views when they land on the
// transparent root background rather than on the sheet or its subviews.
final class PassthroughView: UIView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }
}

/// Three-detent bottom sheet presenting share actions and transfer history.
///
/// Collapsed (middle) detent: shows grab handle, selection count, action
/// buttons, and a peek of the history list. Minimized detent: the same
/// without the history row, for more room above. Expanded detent: slides up to reveal the full
/// history while the peer discovery view scales back behind the scrim.
///
/// The sheet follows a drag on its header, and one on the list: swiping up
/// raises it before the list scrolls, pulling down from the list's top lowers it.
final class TransferCurtainViewController: UIViewController {

    // MARK: - Callbacks (set by the UIViewControllerRepresentable on each update)

    var onShareText:       (() -> Void)?
    var onSharePhoto:      (() -> Void)?
    var onShareFile:       (() -> Void)?
    var onShareContact:    (() -> Void)?
    var onSharePasteboard: (() -> Void)?
    var onClearSelection:  (() -> Void)?

    // MARK: - Model state

    private(set) var selectedCount: Int = 0
    private(set) var history: [TransferRecord] = []
    private(set) var recordsByID: [UUID: TransferRecord] = [:]

    // MARK: - Detent state

    var collapsedOffset: CGFloat = 0
    /// Wide layouts (iPad / Mac landscape) give the curtain its own full-height
    /// column: it stays fully open and can't be dragged, so the grab pill and
    /// the "drag up" hint are hidden.
    var isPinnedExpanded = false {
        didSet {
            guard isPinnedExpanded != oldValue else { return }
            grabPill.isHidden = isPinnedExpanded
            updateScrollArea()
            computeDetents()
            setOffset(isPinnedExpanded ? expandedOffset : collapsedOffset, animated: false)
        }
    }
    /// Smaller share buttons, so a low screen (an iPhone in landscape) shows
    /// more of the history. Only for a pinned sheet: the detents don't know it.
    var hasCompactActions = false {
        didSet {
            guard hasCompactActions != oldValue else { return }
            for button in [textButton, photoButton, fileButton, contactButton, pasteboardButton] {
                button.isCompact = hasCompactActions
            }
            updateActionsHeight()
        }
    }
    var actionsTopConstraint: NSLayoutConstraint?
    var actionsHeightConstraint: NSLayoutConstraint?
    var actionsBottomConstraint: NSLayoutConstraint?
    /// Space between the safe area's top and the fully open sheet.
    var topMargin: CGFloat = 0 {
        didSet { sheetTopConstraint?.constant = topMargin }
    }
    var sheetTopConstraint: NSLayoutConstraint?
    var expandedOffset: CGFloat = 0
    /// Lowest detent: only the actions and the history header show. Equals
    /// `collapsedOffset` when collapsed shows no history row.
    var minimizedOffset: CGFloat = 0
    var currentOffset: CGFloat = 0

    /// Optional SwiftUI content pinned above the sheet (see `setTopAccessory`).
    var topAccessoryHost: UIHostingController<AnyView>?
    /// At the bottom of the screen instead of above the sheet.
    var isTopAccessoryDocked = false
    /// Fading out before it changes places.
    var isTopAccessoryMoving = false
    /// Called with the height the collapsed curtain covers (see `reportCoveredHeight`).
    var onCoveredHeightChange: ((CGFloat) -> Void)?
    var lastReportedCoveredHeight: CGFloat = 0

    // MARK: - Views

    let scrimView = UIView()
    let grabPill = UIView()
    let sheetView = UIView()
    /// The sheet's glass surface, seen at the collapsed detents.
    let sheetGlass = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    /// Opaque surface over `sheetGlass`. Fades in as the sheet expands, so the
    /// full history never has to be read against whatever is behind it.
    let sheetFill = UIView()
    let countLabel = UILabel()
    let clearButton = UIButton(type: .system)
    let textButton = TransferActionButton(
        icon: TransferType.text.systemImage, title: String(localized: "Text"),
        tint: TransferType.text.tintColor
    )
    let photoButton = TransferActionButton(
        icon: TransferType.photo.systemImage, title: String(localized: "Gallery"),
        tint: TransferType.photo.tintColor
    )
    let fileButton = TransferActionButton(
        icon: TransferType.file.systemImage, title: String(localized: "Files"),
        tint: TransferType.file.tintColor
    )
    let contactButton = TransferActionButton(
        icon: TransferType.contact.systemImage, title: String(localized: "Contact"),
        tint: TransferType.contact.tintColor
    )
    let pasteboardButton = TransferActionButton(
        icon: "document.on.clipboard.fill", title: String(localized: "Pasteboard"),
        tint: .systemIndigo
    )
    let headerView = UIView()
    /// Device count and share buttons; hidden while `sharedCardHost` is shown.
    let selectionRow = UIView()
    let actionsRow = UIStackView()
    /// Items shared from another app (see `setSharedCard`).
    var sharedCardHost: UIHostingController<AnyView>?
    /// The part of the list the minimized sheet shows: its first day's heading.
    let historyHeaderHeight: CGFloat = 44
    let hintLabel = UILabel()
    let emptyStateView = HistoryEmptyStateView()
    /// Shown centred when history is disabled and there are no entries.
    let disabledBanner = HistoryDisabledBannerPill()
    private(set) lazy var collectionView = UICollectionView(
        frame: .zero,
        collectionViewLayout: makeHistoryLayout()
    )

    var dataSource: UICollectionViewDiffableDataSource<String, UUID>?

    var thumbnailGate: (any HistoryThumbnailGate)?
    var onDeleteRecord: ((UUID) -> Void)?
    var onTextCopied: (() -> Void)?
    /// Re-send a history record's attachments to the currently selected devices.
    var onSendToDevices: ((TransferRecord) -> Void)?
    var currentPreviewURLs: [URL] = []
    var mediaSavingGate: (any MediaSavingGate)?
    /// See `HistoryViewerController`.
    var showsLivePreviews = true
    #if DEBUG
    /// Set once by the `viewer` scenario.
    var opensLatestTransfer = false {
        didSet {
            guard opensLatestTransfer, !oldValue, let record = history.max(by: { $0.date < $1.date }) else { return }
            openViewer(for: record, at: 1)
            // The viewer covers RootView's own marker for UI tests.
            presentedViewController?.view.accessibilityIdentifier = "scenario.settled"
        }
    }
    #endif

    /// True when the pasteboard has shareable content; combined with the
    /// selection state to enable the Pasteboard button.
    private(set) var isPasteboardAvailable = false
    // Removed once, in deinit, after main-actor access has ceased.
    nonisolated(unsafe) private var pasteboardObservers: [NSObjectProtocol] = []

    /// True when history recording is turned off; drives the disabled banner.
    private(set) var isHistoryDisabled = false
    /// Whether the list currently includes the disabled banner as a global header,
    /// so the layout is only rebuilt when that actually changes.
    var isShowingListBanner = false

    // MARK: - Pan gesture state

    var panStartY: CGFloat = 0
    var panStartOffset: CGFloat = 0
    var panVelocity: CGFloat = 0
    var hasSnappedInitially = false
    var listDrag = ListDrag()

    // MARK: - Lifecycle

    override func loadView() {
        view = PassthroughView()
        view.backgroundColor = .clear
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        buildViewHierarchy()
        setupDataSource()
        setupPanGesture()
        registerPasteboardObservers()
        refreshPasteboardAvailability()
        updateSelectionUI()
        applySnapshot()
    }

    deinit {
        pasteboardObservers.forEach(NotificationCenter.default.removeObserver)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        layoutTopAccessory()
        refreshCollapsedDetent(animated: false)
        guard !hasSnappedInitially, collapsedOffset > 0 else { return }
        hasSnappedInitially = true
        // Defer one run loop so SwiftUI finishes all pending layout passes before
        // we position the sheet. Without this, the sheet snaps to a stale frame.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.computeDetents()
            self.setOffset(self.collapsedOffset, animated: false)
        }
    }

    override var prefersHomeIndicatorAutoHidden: Bool { false }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        layoutTopAccessory()
        computeDetents()
    }

    // MARK: - Public API

    func update(selectedCount: Int) {
        guard selectedCount != self.selectedCount else { return }
        self.selectedCount = selectedCount
        updateSelectionUI()
    }

    /// Re-checks whether the pasteboard has shareable content and refreshes the
    /// Pasteboard button. Driven by the curtain's own pasteboard observers (not
    /// SwiftUI), so the button stays correct the instant the pasteboard changes
    /// even when nothing else on screen does. Uses the permission-free detection
    /// API, so it never triggers the paste disclosure.
    func refreshPasteboardAvailability() {
        let available = PasteboardShareImporter.hasContent
        guard available != isPasteboardAvailable else { return }
        isPasteboardAvailable = available
        updateSelectionUI()
    }

    private func registerPasteboardObservers() {
        guard pasteboardObservers.isEmpty else { return }
        let center = NotificationCenter.default
        // `changedNotification` fires only while the app is active; pair it with
        // a foreground refresh so a copy made in another app is picked up on return.
        for name in [UIPasteboard.changedNotification, UIApplication.didBecomeActiveNotification] {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshPasteboardAvailability() }
            }
            pasteboardObservers.append(token)
        }
    }

    func update(historyDisabled: Bool) {
        guard historyDisabled != isHistoryDisabled else { return }
        isHistoryDisabled = historyDisabled
        refreshBannerLayoutIfNeeded()
        updateDisabledUI()
    }

    func update(history: [TransferRecord]) {
        self.history = history
        recordsByID = Dictionary(uniqueKeysWithValues: history.map { ($0.id, $0) })
        applySnapshot()
    }

    /// Closes what the history opened and brings the sheet back to its resting
    /// detent, once for each share that arrives from another app.
    func makeWay(forShared id: UUID?) {
        guard id != sharedID else { return }
        sharedID = id
        guard id != nil else { return }
        cancelDelete?()
        closeOpenScreens()
        guard !isPinnedExpanded, hasSnappedInitially else { return }
        collectionView.setContentOffset(.zero, animated: false)
        computeDetents()
        setOffset(collapsedOffset, animated: true)
    }
    private var sharedID: UUID?

    /// Closes the viewer, a preview, a share sheet or a save dialog, with
    /// everything on top of them. SwiftUI closes its own sheets, and a
    /// question of the ad network's has to be answered.
    ///
    /// Sharing from the app to itself gets here while the share sheet is still
    /// closing, and UIKit ignores a request made during that. So it's
    /// repeated until nothing is left.
    private func closeOpenScreens(tries: Int = 40) {
        // What was just received is in a window of its own, and so is its preview.
        let roots = view.window?.windowScene?.windows.compactMap(\.rootViewController) ?? []
        let covered = roots.filter { $0.presentedViewController.map(Self.closesForSharedItems) ?? false }
        guard tries > 0, !covered.isEmpty else { return }
        for root in covered {
            guard let open = root.presentedViewController, !open.isBeingDismissed, !open.isBeingPresented,
                  open.presentedViewController?.isBeingDismissed != true else { continue }
            root.dismiss(animated: true)
        }
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(100))
            self?.closeOpenScreens(tries: tries - 1)
        }
    }

    private static func closesForSharedItems(_ screen: UIViewController) -> Bool {
        if screen is QLPreviewController || screen is UIActivityViewController || screen is UIAlertController
            || screen is UIDocumentPickerViewController { return true }
        #if targetEnvironment(macCatalyst)
        return false
        #else
        return screen is HistoryViewerScreen
        #endif
    }

    /// Puts the swiped row back while its delete confirmation is open.
    var cancelDelete: (() -> Void)?

    var scrimEnabled = true
    /// Set before viewDidLoad to constrain the sheet to a centred fixed width.
    /// Nil (default) makes the sheet span the full view width, matching iPhone portrait.
    var maxSheetWidth: CGFloat?

    func setScrimEnabled(_ enabled: Bool) {
        scrimEnabled = enabled
        if !enabled { scrimView.alpha = 0 }
    }

    // MARK: - Selection UI

    func updateSelectionUI() {
        if selectedCount == 0 {
            countLabel.text = String(localized: "Select a device")
            countLabel.textColor = .secondaryLabel
        } else {
            countLabel.text = String(localized: "\(selectedCount) devices connected")
            countLabel.textColor = .label
        }
        let enabled = selectedCount > 0
        clearButton.isHidden = !enabled
        [textButton, photoButton, fileButton, contactButton].forEach { $0.isEnabled = enabled }
        // Pasteboard additionally requires something to share.
        pasteboardButton.isEnabled = enabled && isPasteboardAvailable
    }

    // MARK: - Button actions

    @objc func clearTapped()      { onClearSelection?() }
    @objc func textTapped()       { onShareText?() }
    @objc func photoTapped()      { onSharePhoto?() }
    @objc func fileTapped()       { onShareFile?() }
    @objc func contactTapped()    { onShareContact?() }
    @objc func pasteboardTapped() { onSharePasteboard?() }
}
