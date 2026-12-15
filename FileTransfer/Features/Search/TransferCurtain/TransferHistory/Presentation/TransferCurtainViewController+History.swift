import QuickLook
import UIKit

extension TransferCurtainViewController {

    // MARK: - Cell type dispatch

    enum HistoryCellType {
        case text, contact, singleMedia, multiItem, document
    }

    func cellType(for record: TransferRecord) -> HistoryCellType {
        switch record.type {
        case .text, .document:
            return .text
        case .contact:
            return .contact
        case .photo:
            switch record.attachmentURLs.count {
            case 0:    return .text
            case 1:    return .singleMedia
            default:   return .multiItem
            }
        case .file:
            switch record.attachmentURLs.count {
            case 0:    return .text
            case 1:    return .document
            default:   return .multiItem
            }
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
        }

        let contactReg = UICollectionView.CellRegistration<HistoryContactCell, UUID> { [weak self] cell, _, id in
            guard let self, let record = recordsByID[id] else { return }
            cell.configure(with: record)
        }

        let imageReg = UICollectionView.CellRegistration<HistoryMediaCell, UUID> { [weak self] cell, _, id in
            guard let self, let record = recordsByID[id] else { return }
            cell.configure(with: record, gate: thumbnailGate ?? HistoryThumbnailService())
            attachMoreMenu(to: cell.overflowButton, for: record)
        }

        let multiReg = UICollectionView.CellRegistration<HistoryMultiItemCell, UUID> { [weak self] cell, _, id in
            guard let self, let record = recordsByID[id] else { return }
            cell.configure(with: record, gate: thumbnailGate ?? HistoryThumbnailService())
            attachMoreMenu(to: cell.overflowButton, for: record)
            cell.onItemTap = { [weak self] index in
                guard let self else { return }
                currentPreviewURLs = record.attachmentURLs
                let ql = QLPreviewController()
                ql.dataSource = self
                ql.currentPreviewItemIndex = index
                present(ql, animated: true)
            }
        }

        let docReg = UICollectionView.CellRegistration<HistoryDocumentCell, UUID> { [weak self] cell, _, id in
            guard let self, let record = recordsByID[id] else { return }
            cell.configure(with: record, gate: thumbnailGate ?? HistoryThumbnailService())
            attachMoreMenu(to: cell.overflowButton, for: record)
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
            case .singleMedia:
                return cv.dequeueConfiguredReusableCell(using: imageReg, for: indexPath, item: id)
            case .multiItem:
                return cv.dequeueConfiguredReusableCell(using: multiReg, for: indexPath, item: id)
            case .document:
                return cv.dequeueConfiguredReusableCell(using: docReg, for: indexPath, item: id)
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
        let layout = UICollectionViewCompositionalLayout.list(using: config)
        if isHistoryDisabled && !history.isEmpty {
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
        let share = UIAction(title: "Share", image: UIImage(systemName: "square.and.arrow.up")) { [weak self, weak button] _ in
            guard let self, let button else { return }
            shareAttachments(urls, from: button)
        }
        // Re-evaluated each time the menu opens so the label reflects the current
        // connection count — and is omitted entirely when nothing is connected.
        let send = UIDeferredMenuElement.uncached { [weak self] completion in
            guard let self, selectedCount > 0 else { completion([]); return }
            let title = String(localized: "Send to \(selectedCount) devices")
            let action = UIAction(title: title, image: UIImage(systemName: "paperplane")) { [weak self] _ in
                self?.onSendToDevices?(record)
            }
            completion([action])
        }
        // QuickLook shows all items with a tappable grid/list and swipe navigation
        // when there's more than one; a single item just opens directly.
        let viewTitle = urls.count > 1 ? String(localized: "View All Items") : String(localized: "View")
        let view = UIAction(title: viewTitle, image: UIImage(systemName: "eye")) { [weak self] _ in
            self?.previewAll(urls)
        }
        button.menu = UIMenu(children: [share, send, view])
        button.showsMenuAsPrimaryAction = true
    }

    private func shareAttachments(_ urls: [URL], from sourceView: UIView) {
        guard !urls.isEmpty else { return }
        let activity = UIActivityViewController(activityItems: urls, applicationActivities: nil)
        // Anchor the popover to the tapped button on iPad.
        activity.popoverPresentationController?.sourceView = sourceView
        activity.popoverPresentationController?.sourceRect = sourceView.bounds
        present(activity, animated: true)
    }

    private func previewAll(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        currentPreviewURLs = urls
        let ql = QLPreviewController()
        ql.dataSource = self
        present(ql, animated: true)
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
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel) { _ in
            completion(false)
        })
        alert.addAction(UIAlertAction(title: String(localized: "Delete"), style: .destructive) { [weak self] _ in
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

// MARK: - UICollectionViewDelegate (tap → QuickLook)

extension TransferCurtainViewController: UICollectionViewDelegate {

    func collectionView(_ cv: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        cv.deselectItem(at: indexPath, animated: true)
        guard let id = dataSource?.itemIdentifier(for: indexPath),
              let record = recordsByID[id],
              !record.attachmentURLs.isEmpty else { return }
        currentPreviewURLs = record.attachmentURLs
        let ql = QLPreviewController()
        ql.dataSource = self
        present(ql, animated: true)
    }

    // Sticky section headers clamp to the collection view's own frame, not
    // its content inset — so a content-inset-based gap would stay pinned at
    // a fixed distance from the divider forever, no matter how far the list
    // scrolls. Instead, once scrolling starts, we collapse
    // collectionViewTopConstraint's constant to 0, sliding the collection
    // view's frame (and the header already pinned to its top) up to the
    // divider, while the "RECENT TRANSFERS" overlay fades out in step.
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        let hidden = scrollView.contentOffset.y > 0.5
        guard hidden != isHistoryHeaderHidden else { return }
        isHistoryHeaderHidden = hidden
        collectionViewTopConstraint.constant = hidden ? 0 : historyHeaderHeight
        UIView.animate(withDuration: 0.2) {
            self.historyHeaderView.alpha = hidden ? 0 : 1
            self.view.layoutIfNeeded()
        }
    }
}

// MARK: - QLPreviewControllerDataSource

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
            .flatMap(\.attachmentURLs)
        gate.prefetch(urls)
    }
}
