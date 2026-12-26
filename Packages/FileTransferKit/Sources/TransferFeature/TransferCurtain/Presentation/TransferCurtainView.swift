import CoreUI
import ShareHandoff
import SwiftUI
import UIKit

/// Bridges `TransferCurtainViewController` into the SwiftUI view hierarchy.
///
/// Place this as a full-screen overlay on `SearchView`. The underlying UIKit
/// view controller manages its own positioning (two-detent sheet behavior)
/// inside its view, so no additional SwiftUI frame or offset is needed.
struct TransferCurtainView: UIViewControllerRepresentable {
    @Environment(\.freezesMotion) private var freezesMotion
    var viewModel: SearchViewModel
    var disableScrim: Bool = false
    /// Portrait-only: when set the sheet is centred at this fixed width (iPad).
    /// Nil keeps the default full-width behaviour (iPhone).
    var maxSheetWidth: CGFloat? = nil
    /// Keeps the sheet fully open and non-draggable (wide landscape layouts).
    var pinnedExpanded: Bool = false
    /// Smaller share buttons, for a low screen.
    var compactActions: Bool = false
    /// Space between the safe area's top and the fully open sheet.
    var topMargin: CGFloat = 0

    // Called when the user taps a share action button.
    var onShareText:       () -> Void
    /// A message in the history was copied.
    var onTextCopied:      () -> Void = {}
    var onSharePhoto:      () -> Void
    var onShareFile:       () -> Void
    var onShareContact:    () -> Void
    var onSharePasteboard: () -> Void
    /// Replaces the device count and share buttons while it is set.
    var sharedCard: AnyView? = nil
    /// Content pinned just above the sheet's top edge (the ad banner slot).
    var topAccessory: AnyView? = nil
    /// Reports how much of the bottom edge the collapsed curtain covers.
    var onCoveredHeightChange: ((CGFloat) -> Void)? = nil

    func makeUIViewController(context: Context) -> TransferCurtainViewController {
        let vc = TransferCurtainViewController()
        vc.maxSheetWidth = maxSheetWidth
        return vc
    }

    func updateUIViewController(_ uiViewController: TransferCurtainViewController, context: Context) {
        uiViewController.update(selectedCount: viewModel.connectedPeers.count)
        uiViewController.update(historyDisabled: !viewModel.isHistoryEnabled)
        uiViewController.update(history: viewModel.transferHistory)
        uiViewController.setScrimEnabled(!disableScrim)
        uiViewController.topMargin = topMargin
        uiViewController.isPinnedExpanded = pinnedExpanded
        uiViewController.hasCompactActions = compactActions

        // Refresh callbacks on every SwiftUI update so closures that capture
        // @State variables (like showFilePicker) always stay current.
        uiViewController.onShareText       = onShareText
        uiViewController.onTextCopied      = onTextCopied
        uiViewController.onSharePhoto      = onSharePhoto
        uiViewController.onShareFile       = onShareFile
        uiViewController.onShareContact    = onShareContact
        uiViewController.onSharePasteboard = onSharePasteboard
        uiViewController.onClearSelection = { viewModel.disconnectAll() }
        uiViewController.thumbnailGate   = viewModel.historyThumbnailGate
        uiViewController.mediaSavingGate = viewModel.mediaSavingGate
        uiViewController.showsLivePreviews = !freezesMotion
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "FTLivePreviews") { uiViewController.showsLivePreviews = true }
        uiViewController.opensLatestTransfer = viewModel.opensLatestTransfer
        #endif
        uiViewController.onDeleteRecord  = { viewModel.deleteHistoryRecord($0) }
        uiViewController.onSendToDevices = { viewModel.resendFromHistory($0) }
        uiViewController.onCoveredHeightChange = onCoveredHeightChange
        uiViewController.setTopAccessory(topAccessory)
        uiViewController.setSharedCard(sharedCard)
        uiViewController.makeWay(forShared: viewModel.pendingSharedItems?.id)
    }
}
