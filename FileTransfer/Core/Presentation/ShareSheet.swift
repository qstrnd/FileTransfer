import UIKit

/// Presents the system share sheet for local files from whatever view
/// controller is frontmost — for actions that originate in a SwiftUI menu,
/// where no UIKit presenter is at hand.
enum ShareSheet {
    static func present(_ urls: [URL]) {
        guard !urls.isEmpty,
              let scene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive })
                ?? UIApplication.shared.connectedScenes.first as? UIWindowScene,
              let root = scene.windows.first(where: \.isKeyWindow)?.rootViewController
                ?? scene.windows.first?.rootViewController else { return }
        var presenter = root
        while let presented = presenter.presentedViewController { presenter = presented }
        let activity = UIActivityViewController(activityItems: urls, applicationActivities: nil)
        // iPad / Mac: anchor the popover to the top-trailing corner, where the ⋯ menu is.
        if let popover = activity.popoverPresentationController {
            popover.sourceView = presenter.view
            popover.sourceRect = CGRect(x: presenter.view.bounds.maxX - 44, y: 44, width: 1, height: 1)
        }
        presenter.present(activity, animated: true)
    }
}
