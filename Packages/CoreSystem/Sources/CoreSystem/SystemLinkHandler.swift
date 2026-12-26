import CoreSystemInterfaces
import UIKit

/// Opens links with the system (the default browser) and shares them with
/// the system share sheet.
@MainActor
public final class SystemLinkHandler: LinkHandlingGate {
    public init() {}

    public func open(_ url: URL) {
        UIApplication.shared.open(url)
    }

    public func share(_ url: URL) {
        guard let presenter = topViewController() else { return }
        let activity = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        if let popover = activity.popoverPresentationController {
            popover.sourceView = presenter.view
            popover.sourceRect = CGRect(
                x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 0, height: 0
            )
            popover.permittedArrowDirections = []
        }
        presenter.present(activity, animated: true)
    }

    /// The main window's frontmost controller. Not the key window: that can be
    /// the received-link alert's own window, which hides right after.
    private func topViewController() -> UIViewController? {
        guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
              let root = scene.windows.first?.rootViewController else { return nil }
        var presenter = root
        while let presented = presenter.presentedViewController { presenter = presented }
        return presenter
    }
}
