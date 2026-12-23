import UIKit

extension TransferCurtainViewController {

    // MARK: - Pan gesture

    func setupPanGesture() {
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.delegate = self
        sheetView.addGestureRecognizer(pan)
    }

    /// A pinned sheet can't be dragged, so a swipe on its header, nearly half of
    /// the sheet on an iPhone in landscape, scrolls the list instead of doing
    /// nothing.
    func updateScrollArea() {
        let area: UIView = isPinnedExpanded ? sheetView : collectionView
        area.addGestureRecognizer(collectionView.panGestureRecognizer)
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
