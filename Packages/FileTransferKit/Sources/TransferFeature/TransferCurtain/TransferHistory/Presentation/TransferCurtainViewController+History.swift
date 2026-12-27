import CoreUI
import CoreUtilities
import Domain
import QuickLook
import UIKit

extension TransferCurtainViewController {

    // MARK: - Cell type dispatch

    enum HistoryCellType {
        case text, contact, mosaic
    }

    func cellType(for record: TransferRecord) -> HistoryCellType {
        switch record.type {
        case .text, .document:
            return .text
        case .contact:
            return .contact
        case .photo, .file:
            return record.attachmentURLs.isEmpty ? .text : .mosaic
        }
    }

    // MARK: - Diffable data source

    func setupDataSource() {
        // Cell registrations
        let textReg = UICollectionView.CellRegistration<HistoryTextCell, UUID> { [weak self] cell, _, id in
            guard let record = self?.recordsByID[id] else { return }
            cell.configure(with: record)
            cell.onSizeChange = { [weak cv = self?.collectionView] in
                UIView.animate(withDuration: 0.3) { cv?.performBatchUpdates(nil) }
            }
            self?.attachMoreMenu(to: cell, for: record)
            cell.onCopy = { [weak self] in self?.onTextCopied?() }
            cell.onSelect = { [weak self, weak cell] in self?.clearTextSelection { $0 === cell } }
        }

        let contactReg = UICollectionView.CellRegistration<HistoryContactCell, UUID> { [weak self] cell, _, id in
            guard let self, let record = recordsByID[id] else { return }
            cell.configure(with: record)
        }

        let mosaicReg = UICollectionView.CellRegistration<HistoryMosaicCell, UUID> { [weak self] cell, _, id in
            guard let self, let record = recordsByID[id] else { return }
            cell.configure(with: record, gate: thumbnailGate ?? HistoryThumbnailService())
            attachMoreMenu(to: cell.overflowButton, for: record)
            cell.onItemTap = { [weak self] index in self?.openViewer(for: record, at: index) }
        }

        // Section header registration
        let headerReg = UICollectionView.SupplementaryRegistration<HistorySectionHeaderView>(
            elementKind: UICollectionView.elementKindSectionHeader
        ) { [weak self] header, _, indexPath in
            guard let section = self?.dataSource?.sectionIdentifier(for: indexPath.section) else { return }
            header.configure(title: section)
        }

        // Disabled-history banner registration (global header supplementary).
        let bannerReg = UICollectionView.SupplementaryRegistration<HistoryDisabledBannerSupplementary>(
            elementKind: HistoryDisabledBannerSupplementary.elementKind
        ) { _, _, _ in }

        dataSource = UICollectionViewDiffableDataSource<String, UUID>(
            collectionView: collectionView
        ) { [weak self] cv, indexPath, id in
            guard let self, let record = recordsByID[id] else { return UICollectionViewCell() }
            switch cellType(for: record) {
            case .text:
                return cv.dequeueConfiguredReusableCell(using: textReg, for: indexPath, item: id)
            case .contact:
                return cv.dequeueConfiguredReusableCell(using: contactReg, for: indexPath, item: id)
            case .mosaic:
                return cv.dequeueConfiguredReusableCell(using: mosaicReg, for: indexPath, item: id)
            }
        }

        dataSource?.supplementaryViewProvider = { cv, kind, indexPath in
            if kind == HistoryDisabledBannerSupplementary.elementKind {
                return cv.dequeueConfiguredReusableSupplementary(using: bannerReg, for: indexPath)
            }
            return cv.dequeueConfiguredReusableSupplementary(using: headerReg, for: indexPath)
        }

        collectionView.delegate = self
        collectionView.prefetchDataSource = self
    }

    func applySnapshot() {
        guard let dataSource else { return }
        var snap = NSDiffableDataSourceSnapshot<String, UUID>()

        for (section, records) in groupedBySection(history) {
            snap.appendSections([section])
            snap.appendItems(records.map(\.id), toSection: section)
        }

        dataSource.apply(snap, animatingDifferences: true) { [weak self] in
            self?.refreshCollapsedDetent()
        }
        refreshBannerLayoutIfNeeded()
        updateDisabledUI()
    }

    /// Empty state vs. disabled banner: when history is off, the tray empty
    /// state is replaced by the disabled banner (centred when there are no
    /// entries, or the list's first element — a global header — when there are).
    func updateDisabledUI() {
        let isEmpty = history.isEmpty
        if isHistoryDisabled {
            emptyStateView.isHidden = true
            disabledBanner.isHidden = !isEmpty
        } else {
            disabledBanner.isHidden = true
            emptyStateView.isHidden = !isEmpty
        }
        updateHint()
    }

    /// Rebuilds the layout only when the list's disabled-banner header should
    /// appear or disappear (history off with entries present).
    func refreshBannerLayoutIfNeeded() {
        let shouldShow = isHistoryDisabled && !history.isEmpty
        guard shouldShow != isShowingListBanner else { return }
        isShowingListBanner = shouldShow
        collectionView.setCollectionViewLayout(makeHistoryLayout(), animated: false)
    }

    func makeHistoryLayout() -> UICollectionViewLayout {
        var config = UICollectionLayoutListConfiguration(appearance: .plain)
        config.showsSeparators = false
        config.headerMode = .supplementary
        // The .plain appearance otherwise applies its own opaque background
        // (near-black in dark mode), silently overriding collectionView.backgroundColor.
        config.backgroundColor = .clear
        config.trailingSwipeActionsConfigurationProvider = { [weak self] indexPath in
            guard let self,
                  let id = dataSource?.itemIdentifier(for: indexPath) else { return nil }
            let action = UIContextualAction(style: .destructive, title: String(localized: "Delete")) { [weak self] _, _, completion in
                self?.confirmDelete(id: id, completion: completion)
            }
            action.image = UIImage(systemName: "trash")
            return UISwipeActionsConfiguration(actions: [action])
        }
        let showsBanner = isHistoryDisabled && !history.isEmpty
        let layout = UICollectionViewCompositionalLayout { section, environment in
            var config = config
            // Right below the divider there is nothing to keep a distance from.
            if section == 0, !showsBanner { config.headerTopPadding = Self.firstHeadingTopPadding }
            return NSCollectionLayoutSection.list(using: config, layoutEnvironment: environment)
        }
        if showsBanner {
            // Global header pinned above the first row, so the banner reads as
            // the list's first element when older entries remain.
            let size = NSCollectionLayoutSize(
                widthDimension: .fractionalWidth(1), heightDimension: .estimated(52)
            )
            let banner = NSCollectionLayoutBoundarySupplementaryItem(
                layoutSize: size, elementKind: HistoryDisabledBannerSupplementary.elementKind, alignment: .top
            )
            let layoutConfig = UICollectionViewCompositionalLayoutConfiguration()
            layoutConfig.boundarySupplementaryItems = [banner]
            layout.configuration = layoutConfig
        }
        return layout
    }

    // MARK: - More menu

    /// Builds and attaches the ⋯ overflow menu for a media/document history row.
    func attachMoreMenu(to button: HistoryMoreButton, for record: TransferRecord) {
        let urls = record.attachmentURLs
        let viewTitle = urls.count > 1 ? String(localized: "View All Items") : String(localized: "View")
        let view = UIAction(title: viewTitle, image: UIImage(systemName: "eye")) { [weak self] _ in
            self?.openViewer(for: record, showsGrid: urls.count > 1)
        }
        button.menu = UIMenu(children: [shareAction(urls, from: button), sendAction(for: record), view])
        button.showsMenuAsPrimaryAction = true
    }

    /// The same menu for a message or link, with Copy in place of View.
    private func attachMoreMenu(to cell: HistoryTextCell, for record: TransferRecord) {
        let copy = UIAction(title: String(localized: "Copy"), image: UIImage(systemName: "doc.on.doc")) { [weak cell] _ in
            cell?.copyAll()
        }
        let content: Any = record.link ?? record.detail ?? ""
        let button = cell.overflowButton
        button.menu = UIMenu(children: [copy, shareAction([content], from: button), sendAction(for: record)])
        button.showsMenuAsPrimaryAction = true
    }

    private func shareAction(_ items: [Any], from button: UIButton) -> UIAction {
        UIAction(
            title: String(localized: "Share"), image: UIImage(systemName: "square.and.arrow.up")
        ) { [weak self, weak button] _ in
            guard let self, let button else { return }
            share(items, from: button)
        }
    }

    /// Re-evaluated each time the menu opens so the label reflects the current
    /// connection count — and is omitted entirely when nothing is connected.
    private func sendAction(for record: TransferRecord) -> UIMenuElement {
        UIDeferredMenuElement.uncached { [weak self] completion in
            guard let self, selectedCount > 0 else { completion([]); return }
            let title = String(localized: "Send to \(selectedCount) devices")
            let action = UIAction(title: title, image: UIImage(systemName: "paperplane")) { [weak self] _ in
                self?.onSendToDevices?(record)
            }
            completion([action])
        }
    }

    private func share(_ items: [Any], from sourceView: UIView) {
        guard !items.isEmpty else { return }
        let activity = UIActivityViewController(activityItems: items, applicationActivities: nil)
        // Anchor the popover to the tapped button on iPad.
        activity.popoverPresentationController?.sourceView = sourceView
        activity.popoverPresentationController?.sourceRect = sourceView.bounds
        present(activity, animated: true)
    }

    // MARK: - Viewer

    func openViewer(for record: TransferRecord, at index: Int = 0, showsGrid: Bool = false) {
        let urls = record.attachmentURLs
        guard urls.indices.contains(index), presentedViewController == nil else { return }
        let thumbnails = thumbnailGate ?? HistoryThumbnailService()
        if showsGrid ? urls.contains(where: \.isFolder) : urls[index].isFolder {
            return present(FolderBrowserScreen(root: showsGrid ? .items(urls) : .folder(urls[index]), thumbnails: thumbnails), animated: true)
        }
        // Neither the viewer nor Quick Look shows folders. They're left out,
        // and `places` says where the others are in the transfer.
        let places = urls.indices.filter { !urls[$0].isFolder }
        let files = places.map { urls[$0] }
        let place = places.firstIndex(of: index) ?? 0
        #if targetEnvironment(macCatalyst)
        // On the Mac, Quick Look shows only a still picture inside another
        // screen. Its own window has every item in reach.
        currentPreviewURLs = files
        let preview = QLPreviewController()
        preview.dataSource = self
        preview.currentPreviewItemIndex = place
        present(preview, animated: true)
        #else
        let tapped = dataSource?.indexPath(for: record.id).flatMap(collectionView.cellForItem) as? HistoryMosaicCell
        let viewer = HistoryViewerController(
            urls: files, index: place, firstImage: tapped?.image(for: index), showsGrid: showsGrid,
            gate: thumbnails,
            saving: mediaSavingGate, showsLivePreview: showsLivePreviews
        )
        let screen = HistoryViewerScreen(rootViewController: viewer)
        screen.modalPresentationStyle = .fullScreen
        screen.modalPresentationCapturesStatusBarAppearance = true
        // Grows out of the item's tile, and back into the tile of the last one seen.
        let options = UIViewController.Transition.ZoomOptions()
        options.interactiveDismissShouldBegin = { [weak viewer] in $0.willBegin && viewer?.isZoomedIn != true }
        screen.preferredTransition = .zoom(options: options) { [weak self, weak viewer] _ in
            guard let self, let path = dataSource?.indexPath(for: record.id),
                  let cell = collectionView.cellForItem(at: path) as? HistoryMosaicCell else { return nil }
            return cell.tileView(for: viewer.map { places[$0.index] } ?? index)
        }
        present(screen, animated: true)
        #endif
    }

    /// Confirms before deleting a history record — swiping to delete is easy
    /// to trigger by accident, and the action is permanent.
    /// `completion` is the swipe action's own completion handler: `true`
    /// finishes the delete animation, `false` restores the swiped row.
    private func confirmDelete(id: UUID, completion: @escaping (Bool) -> Void) {
        let alert = UIAlertController(
            title: String(localized: "Delete Transfer?"),
            message: String(localized: "This removes it from your history and can't be undone."),
            preferredStyle: .alert
        )
        cancelDelete = { [weak self] in
            self?.cancelDelete = nil
            completion(false)
        }
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel) { [weak self] _ in
            self?.cancelDelete?()
        })
        alert.addAction(UIAlertAction(title: String(localized: "Delete"), style: .destructive) { [weak self] _ in
            self?.cancelDelete = nil
            self?.onDeleteRecord?(id)
            completion(true)
        })
        present(alert, animated: true)
    }

    // MARK: - Section grouping

    private func groupedBySection(_ records: [TransferRecord]) -> [(String, [TransferRecord])] {
        var orderedSections: [String] = []
        var groups: [String: [TransferRecord]] = [:]

        for record in records.sorted(by: { $0.date > $1.date }) {
            let section = sectionTitle(for: record.date)
            if groups[section] == nil { orderedSections.append(section) }
            groups[section, default: []].append(record)
        }
        return orderedSections.map { ($0, groups[$0]!) }
    }

    private func sectionTitle(for date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date)     { return String(localized: "Today").localizedUppercase }
        if cal.isDateInYesterday(date) { return String(localized: "Yesterday").localizedUppercase }
        let sevenDaysAgo = cal.date(byAdding: .day, value: -7, to: .now) ?? .now
        if date > sevenDaysAgo {
            return date.formatted(.dateTime.weekday(.wide)).uppercased()
        }
        return date.formatted(.dateTime.month(.wide).day()).uppercased()
    }
}

// MARK: - UICollectionViewDelegate (tap → viewer)

extension TransferCurtainViewController: UICollectionViewDelegate {

    func collectionView(_ cv: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        cv.deselectItem(at: indexPath, animated: true)
        guard let id = dataSource?.itemIdentifier(for: indexPath),
              let record = recordsByID[id] else { return }
        openViewer(for: record)
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        holdList()
        updateHint()
    }

    func scrollViewWillEndDragging(
        _ scrollView: UIScrollView, withVelocity velocity: CGPoint,
        targetContentOffset: UnsafeMutablePointer<CGPoint>
    ) {
        // The fling is the sheet's.
        if listDrag.movesSheet { targetContentOffset.pointee.y = listDrag.listOffset }
    }
}

// MARK: - QLPreviewControllerDataSource (Mac)

extension TransferCurtainViewController: QLPreviewControllerDataSource {

    func numberOfPreviewItems(in controller: QLPreviewController) -> Int {
        currentPreviewURLs.count
    }

    func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
        currentPreviewURLs[index] as NSURL
    }
}

// MARK: - UICollectionViewDataSourcePrefetching

extension TransferCurtainViewController: UICollectionViewDataSourcePrefetching {

    func collectionView(_ cv: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        guard let gate = thumbnailGate else { return }
        let urls = indexPaths
            .compactMap { dataSource?.itemIdentifier(for: $0) }
            .compactMap { recordsByID[$0] }
            .flatMap { $0.attachmentURLs.prefix(MosaicLayout.maxTiles) }
        gate.prefetch(urls)
    }
}
