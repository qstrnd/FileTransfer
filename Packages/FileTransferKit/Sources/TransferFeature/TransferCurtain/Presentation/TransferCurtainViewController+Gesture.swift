import CoreUI
import UIKit

extension TransferCurtainViewController {

    // MARK: - Pan gesture

    func setupPanGesture() {
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.delegate = self
        sheetView.addGestureRecognizer(pan)
        collectionView.panGestureRecognizer.addTarget(self, action: #selector(handleListPan(_:)))
        updateScrollArea()
        view.addGestureRecognizer(TapObserver { [weak self] tap in
            self?.clearTextSelection { $0.isOnText(tap.location(in: $0)) }
        })
    }

    /// Text selected in the messages, except in the one to keep.
    func clearTextSelection(except isKept: (HistoryTextCell) -> Bool = { _ in false }) {
        for case let cell as HistoryTextCell in collectionView.visibleCells where !isKept(cell) { cell.clearSelection() }
    }

    /// A pinned sheet can't be dragged, so a swipe on its header, nearly half of
    /// the sheet on an iPhone in landscape, scrolls the list instead of doing
    /// nothing.
    func updateScrollArea() {
        let area: UIView = isPinnedExpanded ? sheetView : collectionView
        area.addGestureRecognizer(collectionView.panGestureRecognizer)
        // Without it a list too short to scroll wouldn't notice a swipe.
        collectionView.alwaysBounceVertical = !isPinnedExpanded
    }

    @objc func handlePan(_ pan: UIPanGestureRecognizer) {
        let y = pan.location(in: view).y
        switch pan.state {
        case .began:
            panStartY = y
            panStartOffset = currentOffset
        case .changed:
            panVelocity = pan.velocity(in: view).y
            setOffset(panStartOffset + (y - panStartY), animated: false)
        case .ended, .cancelled:
            snapToDetent(velocity: panVelocity)
        default:
            break
        }
    }
}

// MARK: - Dragging the sheet by its list

extension TransferCurtainViewController {

    struct ListDrag {
        /// The finger's distance from where it started, at its last move.
        var translation: CGFloat = 0
        /// Only a drag that starts at the list's top lowers the sheet, so
        /// scrolling back up never closes it by accident.
        var startedAtTop = false
        /// Where the list was at the last move.
        var listOffset: CGFloat = 0
        /// The sheet is moving, so the list stays where it was.
        var movesSheet = false
    }

    private var listTop: CGFloat { -collectionView.adjustedContentInset.top }

    @objc func handleListPan(_ pan: UIPanGestureRecognizer) {
        guard !isPinnedExpanded, hasSnappedInitially else { return }
        let translation = pan.translation(in: view).y
        switch pan.state {
        case .began:
            listDrag = ListDrag(
                translation: translation, startedAtTop: collectionView.contentOffset.y <= listTop + 0.5,
                listOffset: collectionView.contentOffset.y
            )
        case .changed:
            let distance = translation - listDrag.translation
            listDrag.translation = translation
            listDrag.movesSheet = Self.listDragMovesSheet(
                distance: distance, isOpen: currentOffset <= expandedOffset,
                startedAtTop: listDrag.startedAtTop, isAtTop: listDrag.listOffset <= listTop + 0.5
            )
            if listDrag.movesSheet {
                setOffset(currentOffset + distance, animated: false)
                holdList()
            }
            listDrag.listOffset = collectionView.contentOffset.y
        case .ended, .cancelled:
            guard listDrag.movesSheet || currentOffset > expandedOffset else { return }
            listDrag.movesSheet = false
            snapToDetent(velocity: pan.velocity(in: view).y)
        default:
            break
        }
    }

    /// Whether a finger moving `distance` over the list moves the sheet (up is
    /// negative) instead of scrolling: up until it's open, and down from the top.
    static func listDragMovesSheet(distance: CGFloat, isOpen: Bool, startedAtTop: Bool, isAtTop: Bool) -> Bool {
        if !isOpen { return true }
        return distance > 0 && startedAtTop && isAtTop
    }

    /// The list scrolls by itself during a drag; this takes that back.
    func holdList() {
        guard listDrag.movesSheet, collectionView.contentOffset.y != listDrag.listOffset else { return }
        collectionView.contentOffset.y = listDrag.listOffset
    }
}

// MARK: - UIGestureRecognizerDelegate

extension TransferCurtainViewController: UIGestureRecognizerDelegate {

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer is UIPanGestureRecognizer else { return true }
        guard !isPinnedExpanded else { return false }
        // Only begin pan when the touch originates in the grab pill / header area.
        let point = gestureRecognizer.location(in: sheetView)
        return point.y <= headerView.frame.maxY + 10
    }
}
