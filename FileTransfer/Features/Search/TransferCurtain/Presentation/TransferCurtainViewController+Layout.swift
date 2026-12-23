import SwiftUI
import UIKit

extension TransferCurtainViewController {

    // MARK: - Detent math

    func computeDetents() {
        guard sheetView.bounds.height > 0 else { return }
        if isPinnedExpanded {
            expandedOffset = 0
            collapsedOffset = 0
            minimizedOffset = 0
            return
        }
        // Fixed layout constants avoid reading subview frames that may be 0
        // in early layout passes before Auto Layout resolves the full tree.
        //   grab area:        8 (top pad) + 5 (pill) + 8 (bottom pad) = 21
        //   selection row:   36 + 12 (gap below)                      = 48
        //   actions row:     80 + 14 (gap) + 1 (divider)              = 95
        //   history header:  historyHeaderHeight (44)
        let minimizedPeek: CGFloat = 21 + 48 + 95 + historyHeaderHeight   // = 208
        var peek = minimizedPeek
        // In portrait there is room below the peer list, so the collapsed
        // sheet also reveals the most recent transfer instead of only the
        // "Recent transfers" header — the list reads as content, not chrome.
        if isPortrait, let firstItemBottom = firstHistoryItemBottom() {
            peek = min(peek + firstItemBottom + 8, sheetView.bounds.height * Self.maxCollapsedFraction)
        }
        expandedOffset = 0
        collapsedOffset = max(0, sheetView.bounds.height - peek)
        // Dragging below the collapsed detent minimizes the sheet to just the
        // actions and the history header. It only differs from collapsed when
        // collapsed also reveals the latest transfer.
        minimizedOffset = max(collapsedOffset, sheetView.bounds.height - minimizedPeek)
        // Content above is laid out for the collapsed detent; minimizing only
        // uncovers more of it.
        reportCoveredHeight(peek: peek)
    }

    /// Tells SwiftUI how much of the screen bottom the collapsed curtain (and
    /// its top accessory) covers, so content above can stay clear of it.
    private func reportCoveredHeight(peek: CGFloat) {
        var covered = peek
        if let accessory = topAccessoryHost?.view {
            let height = accessory.systemLayoutSizeFitting(
                CGSize(width: max(0, sheetView.bounds.width - 32), height: UIView.layoutFittingCompressedSize.height)
            ).height
            if height > 1 { covered += height + 10 }
        }
        guard abs(covered - lastReportedCoveredHeight) >= 1 else { return }
        lastReportedCoveredHeight = covered
        // Deferred: this runs inside layout, which may be inside a SwiftUI update.
        Task { @MainActor [weak self] in self?.onCoveredHeightChange?(covered) }
    }

    /// The collapsed sheet never covers more than this share of its height,
    /// so a tall first row (a media grid) can't push the peers out of view.
    static let maxCollapsedFraction: CGFloat = 0.45

    var isPortrait: Bool { view.bounds.height > view.bounds.width }

    /// Bottom edge of the first history row (including its section header),
    /// in the collection view's content coordinates, or nil when there is
    /// no history to show.
    func firstHistoryItemBottom() -> CGFloat? {
        guard !history.isEmpty, collectionView.numberOfSections > 0,
              collectionView.numberOfItems(inSection: 0) > 0,
              let attributes = collectionView.collectionViewLayout
                .layoutAttributesForItem(at: IndexPath(item: 0, section: 0)),
              attributes.frame.height > 0 else { return nil }
        return attributes.frame.maxY
    }

    /// Recomputes the detents after the history changed and keeps a sheet
    /// resting at the collapsed or minimized detent there at its new height.
    func refreshCollapsedDetent(animated: Bool = true) {
        let wasMinimized = minimizedOffset > collapsedOffset && abs(currentOffset - minimizedOffset) < 1
        let wasCollapsed = !wasMinimized && abs(currentOffset - collapsedOffset) < 1
        let previous = (collapsed: collapsedOffset, minimized: minimizedOffset)
        computeDetents()
        guard hasSnappedInitially else { return }
        if wasCollapsed, abs(collapsedOffset - previous.collapsed) >= 1 {
            setOffset(collapsedOffset, animated: animated)
        } else if wasMinimized, abs(minimizedOffset - previous.minimized) >= 1 {
            setOffset(minimizedOffset, animated: animated)
        }
    }

    func setOffset(_ offset: CGFloat, animated: Bool) {
        let clamped = max(expandedOffset, min(minimizedOffset, offset))
        currentOffset = clamped

        let ty = CGAffineTransform(translationX: 0, y: clamped)
        // 0 at the collapsed detent and below it, 1 fully expanded.
        let range = collapsedOffset - expandedOffset
        let progress = range > 0 ? max(0, 1.0 - (clamped - expandedOffset) / range) : 0.0
        // A pinned sheet is always open, whatever its detents say.
        let fillAlpha = isPinnedExpanded ? 1 : progress
        let scrimAlpha = scrimEnabled ? CGFloat(progress) * 0.45 : 0

        if animated {
            let params = UISpringTimingParameters(dampingRatio: 0.78, initialVelocity: .zero)
            let anim = UIViewPropertyAnimator(duration: 0.5, timingParameters: params)
            anim.addAnimations {
                self.sheetView.transform = ty
                self.scrimView.alpha = scrimAlpha
                self.applyFill(alpha: fillAlpha)
                self.applyTopAccessory(transform: ty, progress: progress)
            }
            anim.startAnimation()
        } else {
            sheetView.transform = ty
            scrimView.alpha = scrimAlpha
            applyFill(alpha: fillAlpha)
            applyTopAccessory(transform: ty, progress: progress)
        }

        hintLabel.isHidden = isPinnedExpanded || progress > 0.5
    }

    /// Fades in the opaque surface. The list gets the same color: the system
    /// picks the tone of its scroll edge effect from the list's own background,
    /// and over a clear one a dark photo turns the edge dark in light mode.
    private func applyFill(alpha: CGFloat) {
        sheetFill.alpha = alpha
        collectionView.backgroundColor = .transferCurtainBackground.withAlphaComponent(alpha)
    }

    /// The accessory rides on top of the sheet and fades out as the sheet
    /// expands (it would leave the screen anyway).
    private func applyTopAccessory(transform: CGAffineTransform, progress: CGFloat) {
        guard let accessory = topAccessoryHost?.view else { return }
        accessory.transform = transform
        accessory.alpha = max(0, 1 - progress * 2)
    }

    // MARK: - Top accessory

    /// Hosts SwiftUI content just above the sheet's top edge (the ad banner).
    /// Pass nil to remove it.
    func setTopAccessory(_ content: AnyView?) {
        guard let content else {
            topAccessoryHost?.willMove(toParent: nil)
            topAccessoryHost?.view.removeFromSuperview()
            topAccessoryHost?.removeFromParent()
            topAccessoryHost = nil
            return
        }
        if let host = topAccessoryHost {
            host.rootView = content
            return
        }
        let host = UIHostingController(rootView: content)
        host.sizingOptions = .intrinsicContentSize
        host.view.backgroundColor = .clear
        host.view.translatesAutoresizingMaskIntoConstraints = false
        addChild(host)
        view.insertSubview(host.view, belowSubview: sheetView)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: sheetView.leadingAnchor, constant: 16),
            host.view.trailingAnchor.constraint(equalTo: sheetView.trailingAnchor, constant: -16),
            host.view.bottomAnchor.constraint(equalTo: sheetView.topAnchor, constant: -10),
        ])
        host.didMove(toParent: self)
        topAccessoryHost = host
        setOffset(currentOffset, animated: false)
    }

    func snapToDetent(velocity: CGFloat) {
        let detents = [expandedOffset, collapsedOffset, minimizedOffset]
        setOffset(Self.detent(for: currentOffset, velocity: velocity, detents: detents), animated: true)
    }

    /// Where a drag released at `offset` comes to rest: a fling moves on to the
    /// next detent in its direction, a slow release settles on the nearest one.
    static func detent(for offset: CGFloat, velocity: CGFloat, detents: [CGFloat]) -> CGFloat {
        let sorted = Array(Set(detents)).sorted()
        guard let nearest = sorted.min(by: { abs($0 - offset) < abs($1 - offset) }) else { return offset }
        guard abs(velocity) > 500 else { return nearest }
        if velocity > 0 {
            return sorted.first(where: { $0 > offset + 1 }) ?? sorted.last!
        } else {
            return sorted.last(where: { $0 < offset - 1 }) ?? sorted.first!
        }
    }

    // MARK: - View hierarchy

    private static let sheetCornerRadius: CGFloat = 34

    func buildViewHierarchy() {
        // Scrim — full-screen dimming behind the sheet
        scrimView.backgroundColor = .black
        scrimView.alpha = 0
        scrimView.isUserInteractionEnabled = false
        scrimView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scrimView)

        // Sheet card
        // No layer shadow: the sheet itself is clear and glass draws its own.
        sheetGlass.cornerConfiguration = .corners(
            topLeftRadius: .fixed(Self.sheetCornerRadius), topRightRadius: .fixed(Self.sheetCornerRadius),
            bottomLeftRadius: nil, bottomRightRadius: nil
        )
        sheetFill.backgroundColor = .transferCurtainBackground
        sheetFill.layer.cornerRadius = Self.sheetCornerRadius
        sheetFill.layer.cornerCurve = .continuous
        sheetFill.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        sheetFill.alpha = 0
        for surface in [sheetGlass, sheetFill] {
            surface.frame = sheetView.bounds
            surface.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            sheetView.addSubview(surface)
        }
        sheetView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(sheetView)

        // Grab pill
        grabPill.backgroundColor = .systemFill
        grabPill.layer.cornerRadius = 2.5
        grabPill.translatesAutoresizingMaskIntoConstraints = false
        sheetView.addSubview(grabPill)

        // Header container
        headerView.translatesAutoresizingMaskIntoConstraints = false
        sheetView.addSubview(headerView)

        // Selection row
        countLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        countLabel.translatesAutoresizingMaskIntoConstraints = false

        var clearConfig = UIButton.Configuration.glass()
        clearConfig.attributedTitle = AttributedString(String(localized: "Disconnect All"),
            attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 14, weight: .medium)]))
        clearConfig.cornerStyle = .capsule
        clearConfig.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 12, bottom: 7, trailing: 12)
        clearButton.configuration = clearConfig
        clearButton.translatesAutoresizingMaskIntoConstraints = false
        clearButton.addTarget(self, action: #selector(clearTapped), for: .touchUpInside)

        let selRow = UIView()
        selRow.translatesAutoresizingMaskIntoConstraints = false
        selRow.addSubview(countLabel)
        selRow.addSubview(clearButton)
        headerView.addSubview(selRow)

        // Action buttons row
        textButton.addTarget(self,       action: #selector(textTapped),       for: .touchUpInside)
        photoButton.addTarget(self,      action: #selector(photoTapped),      for: .touchUpInside)
        fileButton.addTarget(self,       action: #selector(fileTapped),       for: .touchUpInside)
        contactButton.addTarget(self,    action: #selector(contactTapped),    for: .touchUpInside)
        pasteboardButton.addTarget(self, action: #selector(pasteboardTapped), for: .touchUpInside)

        // Pasteboard sits top-left; contact sharing is suspended (see
        // TransferFeatureFlags) so its button is omitted when off, letting the
        // remaining actions fill the row.
        let actionButtons: [UIView] = TransferFeatureFlags.contactSharing
            ? [pasteboardButton, contactButton, fileButton, photoButton, textButton]
            : [pasteboardButton, fileButton, photoButton, textButton]
        let actionsRow = UIStackView(arrangedSubviews: actionButtons)
        actionsRow.axis = .horizontal
        actionsRow.distribution = .fillEqually
        actionsRow.translatesAutoresizingMaskIntoConstraints = false
        headerView.addSubview(actionsRow)

        let divider = UIView()
        divider.backgroundColor = .separator
        divider.translatesAutoresizingMaskIntoConstraints = false
        headerView.addSubview(divider)

        // History section header — overlays the top of the collection view (see
        // below); brought back to front after the collection view is added so
        // it draws above scrolled content instead of being covered by it.
        historyHeaderView.translatesAutoresizingMaskIntoConstraints = false
        sheetView.addSubview(historyHeaderView)

        let historyTitle = UILabel()
        historyTitle.text = String(localized: "Recent Transfers").localizedUppercase
        historyTitle.font = .systemFont(ofSize: 12, weight: .semibold)
        historyTitle.textColor = .secondaryLabel
        historyTitle.translatesAutoresizingMaskIntoConstraints = false
        historyHeaderView.addSubview(historyTitle)

        hintLabel.text = String(localized: "Drag up for full history")
        hintLabel.font = .systemFont(ofSize: 12)
        hintLabel.textColor = .secondaryLabel
        hintLabel.textAlignment = .right
        hintLabel.setContentHuggingPriority(.required, for: .horizontal)
        hintLabel.translatesAutoresizingMaskIntoConstraints = false
        historyHeaderView.addSubview(hintLabel)

        // Collection view — anchored below the divider via collectionViewTopConstraint
        // (see its declaration), so history content starts in the same place
        // historyHeaderView occupies at rest. As the list scrolls, the sticky
        // section header rises to that same spot while historyHeaderView
        // fades out (see scrollViewDidScroll).
        collectionView.backgroundColor = .clear
        collectionView.showsVerticalScrollIndicator = false
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        sheetView.addSubview(collectionView)
        sheetView.bringSubviewToFront(historyHeaderView)

        collectionViewTopConstraint = collectionView.topAnchor.constraint(
            equalTo: headerView.bottomAnchor, constant: historyHeaderHeight
        )

        // Empty state
        emptyStateView.translatesAutoresizingMaskIntoConstraints = false
        emptyStateView.isHidden = true
        sheetView.addSubview(emptyStateView)

        // Disabled-history banner, centred where the empty state sits (shown
        // only when history is off and there are no entries; when entries
        // exist the banner instead becomes the list's first element).
        disabledBanner.translatesAutoresizingMaskIntoConstraints = false
        disabledBanner.isHidden = true
        sheetView.addSubview(disabledBanner)

        let sheetTop = sheetView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: topMargin)
        sheetTopConstraint = sheetTop
        NSLayoutConstraint.activate([
            // Scrim — full screen
            scrimView.topAnchor.constraint(equalTo: view.topAnchor),
            scrimView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrimView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrimView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            // Sheet — below status bar, extends to screen bottom
            sheetTop,
            sheetView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        // Sheet horizontal placement: full-width on iPhone, centred+capped on iPad.
        // Full width means the safe area's width: a screen with a side column
        // (iPhone Duo's outer screen keeps its camera and status there) must
        // not have the sheet run underneath it. Other iPhones have no side
        // insets in portrait, so the sheet still spans the screen.
        if let maxWidth = maxSheetWidth {
            NSLayoutConstraint.activate([
                sheetView.centerXAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerXAnchor),
                sheetView.widthAnchor.constraint(equalToConstant: maxWidth),
            ])
        } else {
            NSLayoutConstraint.activate([
                sheetView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
                sheetView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            ])
        }

        NSLayoutConstraint.activate([
            // Grab pill: centered at top of sheet
            grabPill.centerXAnchor.constraint(equalTo: sheetView.centerXAnchor),
            grabPill.topAnchor.constraint(equalTo: sheetView.topAnchor, constant: 8),
            grabPill.widthAnchor.constraint(equalToConstant: 38),
            grabPill.heightAnchor.constraint(equalToConstant: 5),

            // Header view
            headerView.topAnchor.constraint(equalTo: grabPill.bottomAnchor, constant: 8),
            headerView.leadingAnchor.constraint(equalTo: sheetView.leadingAnchor, constant: 20),
            headerView.trailingAnchor.constraint(equalTo: sheetView.trailingAnchor, constant: -20),

            // Selection row
            selRow.topAnchor.constraint(equalTo: headerView.topAnchor),
            selRow.leadingAnchor.constraint(equalTo: headerView.leadingAnchor),
            selRow.trailingAnchor.constraint(equalTo: headerView.trailingAnchor),
            selRow.heightAnchor.constraint(equalToConstant: 36),
            countLabel.leadingAnchor.constraint(equalTo: selRow.leadingAnchor),
            countLabel.centerYAnchor.constraint(equalTo: selRow.centerYAnchor),
            clearButton.trailingAnchor.constraint(equalTo: selRow.trailingAnchor),
            clearButton.centerYAnchor.constraint(equalTo: selRow.centerYAnchor),

            // Actions row
            actionsRow.topAnchor.constraint(equalTo: selRow.bottomAnchor, constant: 12),
            actionsRow.leadingAnchor.constraint(equalTo: headerView.leadingAnchor),
            actionsRow.trailingAnchor.constraint(equalTo: headerView.trailingAnchor),
            actionsRow.heightAnchor.constraint(equalToConstant: 80),

            // Divider below actions
            divider.topAnchor.constraint(equalTo: actionsRow.bottomAnchor, constant: 14),
            divider.leadingAnchor.constraint(equalTo: headerView.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: headerView.trailingAnchor),
            divider.heightAnchor.constraint(equalToConstant: 0.5),
            divider.bottomAnchor.constraint(equalTo: headerView.bottomAnchor),

            // History section header — overlays the top of the collection view
            historyHeaderView.topAnchor.constraint(equalTo: headerView.bottomAnchor),
            historyHeaderView.leadingAnchor.constraint(equalTo: sheetView.leadingAnchor, constant: 20),
            historyHeaderView.trailingAnchor.constraint(equalTo: sheetView.trailingAnchor, constant: -20),
            historyHeaderView.heightAnchor.constraint(equalToConstant: historyHeaderHeight),
            historyTitle.leadingAnchor.constraint(equalTo: historyHeaderView.leadingAnchor),
            historyTitle.centerYAnchor.constraint(equalTo: historyHeaderView.centerYAnchor),
            hintLabel.trailingAnchor.constraint(equalTo: historyHeaderView.trailingAnchor),
            hintLabel.centerYAnchor.constraint(equalTo: historyHeaderView.centerYAnchor),
            hintLabel.leadingAnchor.constraint(greaterThanOrEqualTo: historyTitle.trailingAnchor, constant: 8),

            // Collection view: top constraint is collectionViewTopConstraint
            // (activated below), animated between historyHeaderHeight (rest)
            // and 0 (scrolled) — see collectionViewTopConstraint's doc comment.
            collectionViewTopConstraint,
            collectionView.leadingAnchor.constraint(equalTo: sheetView.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: sheetView.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: sheetView.bottomAnchor),

            // Empty state
            emptyStateView.centerXAnchor.constraint(equalTo: collectionView.centerXAnchor),
            emptyStateView.topAnchor.constraint(equalTo: collectionView.topAnchor, constant: 56),
            emptyStateView.widthAnchor.constraint(equalTo: collectionView.widthAnchor, constant: -48),

            // Disabled banner — centred near the top of the list area.
            disabledBanner.centerXAnchor.constraint(equalTo: collectionView.centerXAnchor),
            disabledBanner.topAnchor.constraint(equalTo: collectionView.topAnchor, constant: 24),
            disabledBanner.widthAnchor.constraint(equalTo: collectionView.widthAnchor, constant: -40),
        ])
    }
}
