import SwiftUI
import UIKit

/// The content above the sheet's top edge (the ad banner). While the sheet is
/// open there's no room above it, so the same view moves to the bottom of the
/// screen, over the end of the history. It is one view in both places: a
/// second copy would count as a second ad.
extension TransferCurtainViewController {

    /// Hosts SwiftUI content just above the sheet's top edge.
    /// Pass nil to remove it.
    func setTopAccessory(_ content: AnyView?) {
        guard let content else {
            topAccessoryHost?.willMove(toParent: nil)
            topAccessoryHost?.view.removeFromSuperview()
            topAccessoryHost?.removeFromParent()
            topAccessoryHost = nil
            isTopAccessoryDocked = false
            isTopAccessoryMoving = false
            updateListInsets()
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
            host.view.bottomAnchor.constraint(equalTo: sheetView.topAnchor, constant: -Self.accessoryGap),
        ])
        host.didMove(toParent: self)
        topAccessoryHost = host
        setOffset(currentOffset, animated: false)
    }

    /// Space between the accessory and the sheet's top edge.
    static let accessoryGap: CGFloat = 10

    /// 0 while the accessory is empty (no ad).
    var topAccessoryHeight: CGFloat {
        guard let accessory = topAccessoryHost?.view else { return 0 }
        return accessory.systemLayoutSizeFitting(
            CGSize(width: max(0, sheetView.bounds.width - 32), height: UIView.layoutFittingCompressedSize.height)
        ).height
    }

    /// Whether the accessory belongs at the bottom, for a sheet that is
    /// `progress` of the way from collapsed (0) to open (1). The two limits
    /// differ so a finger resting halfway doesn't make it flicker.
    static func docksAccessory(progress: CGFloat, isDocked: Bool) -> Bool {
        progress > (isDocked ? 0.4 : 0.6)
    }

    /// Above the sheet the accessory moves with it, and fades out as the sheet
    /// rises towards the top of the screen.
    func rideTopAccessory(transform: CGAffineTransform, progress: CGFloat) {
        guard let accessory = topAccessoryHost?.view, !isTopAccessoryDocked, !isTopAccessoryMoving else { return }
        accessory.transform = transform
        accessory.alpha = max(0, 1 - progress * 2)
    }

    /// Moves the accessory to the bottom or back above the sheet: it fades out
    /// where it is and comes back in the other place.
    func updateTopAccessoryDock(progress: CGFloat) {
        // Before the first snap the sheet counts as open.
        guard hasSnappedInitially, let accessory = topAccessoryHost?.view, !isTopAccessoryMoving else { return }
        let docks = Self.docksAccessory(progress: progress, isDocked: isTopAccessoryDocked)
        guard docks != isTopAccessoryDocked else { return }
        isTopAccessoryMoving = true
        UIView.animate(withDuration: 0.15, delay: 0, options: .beginFromCurrentState) {
            accessory.alpha = 0
        } completion: { [weak self] _ in
            guard let self, topAccessoryHost?.view === accessory else { return }
            isTopAccessoryMoving = false
            isTopAccessoryDocked = docks
            accessory.layer.removeAllAnimations()
            if docks {
                view.bringSubviewToFront(accessory)
                accessory.transform = dockTransform.translatedBy(x: 0, y: 24)
            } else {
                view.insertSubview(accessory, belowSubview: sheetView)
                accessory.transform = CGAffineTransform(translationX: 0, y: currentOffset)
            }
            UIView.animate(springDuration: 0.4, bounce: 0.2, options: .allowUserInteraction) {
                if docks {
                    accessory.alpha = 1
                    accessory.transform = self.dockTransform
                }
                self.updateListInsets()
                // Also moves it back if the sheet has turned round meanwhile.
                self.setOffset(self.currentOffset, animated: false)
            }
        }
    }

    /// From its place above the sheet's resting frame to the screen's bottom.
    private var dockTransform: CGAffineTransform {
        let sheetTop = sheetView.center.y - sheetView.bounds.height / 2
        let bottom = view.bounds.height - max(view.safeAreaInsets.bottom, 12)
        return CGAffineTransform(translationX: 0, y: bottom - (sheetTop - Self.accessoryGap))
    }

    /// After a layout change: the screen's size, or an ad that came or went.
    func layoutTopAccessory() {
        updateListInsets()
        guard isTopAccessoryDocked, !isTopAccessoryMoving else { return }
        topAccessoryHost?.view.transform = dockTransform
    }

    /// Lets the history's last row scroll clear of the docked accessory.
    func updateListInsets() {
        var bottom = view.safeAreaInsets.bottom + 20
        if isTopAccessoryDocked, topAccessoryHeight > 1 { bottom += topAccessoryHeight }
        guard collectionView.contentInset.bottom != bottom else { return }
        collectionView.contentInset.bottom = bottom
    }
}
