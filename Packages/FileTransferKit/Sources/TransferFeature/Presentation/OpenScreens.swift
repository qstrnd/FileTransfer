import QuickLook
import UIKit

/// The UIKit screens over the app: the viewer, previews, share sheets and save
/// dialogs. SwiftUI closes its own.
///
/// Goes through the windows instead of the view that opened them: under a
/// full-screen viewer that view is out of its window, and SwiftUI doesn't
/// update it until the viewer is gone.
public enum OpenScreens {
    /// Whether the app is in front with no sheet, viewer or dialog open.
    public static var areNone: Bool {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
        guard let scene else { return false }
        return scene.windows.allSatisfy { $0.rootViewController?.presentedViewController == nil }
    }

    /// Closes them, with everything on top of them. A question of the ad
    /// network's stays: it has to be answered.
    ///
    /// Sharing from the app to itself gets here while the share sheet is still
    /// closing, and UIKit ignores a request made during that. So it's
    /// repeated until nothing is left.
    ///
    /// - Returns: that work, so a test can wait until it's over.
    @discardableResult
    public static func closeForSharedItems() -> Task<Void, Never> {
        var isOpen = closeOnce()
        return Task {
            for _ in 0..<40 where isOpen {
                try? await Task.sleep(for: .milliseconds(100))
                isOpen = closeOnce()
            }
        }
    }

    /// Returns whether there was anything to close.
    private static func closeOnce() -> Bool {
        // What was just received is in a window of its own, and so is its preview.
        let covered = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }.flatMap(\.windows).compactMap(\.rootViewController)
            .filter { $0.presentedViewController.map(closes) ?? false }
        for root in covered {
            guard let open = root.presentedViewController, !open.isBeingDismissed, !open.isBeingPresented,
                  open.presentedViewController?.isBeingDismissed != true else { continue }
            root.dismiss(animated: true)
        }
        return !covered.isEmpty
    }

    private static func closes(_ screen: UIViewController) -> Bool {
        if screen is QLPreviewController || screen is FolderBrowserScreen || screen is UIActivityViewController || screen is UIAlertController
            || screen is UIDocumentPickerViewController { return true }
        #if targetEnvironment(macCatalyst)
        return false
        #else
        return screen is HistoryViewerScreen
        #endif
    }
}
