import SafariServices
import SwiftUI

/// A web page inside the app, with a button to close it.
public struct WebPageView: UIViewControllerRepresentable {
    let url: URL

    public init(url: URL) {
        self.url = url
    }

    public func makeUIViewController(context: Context) -> SFSafariViewController {
        let controller = SFSafariViewController(url: url)
        controller.dismissButtonStyle = .close
        return controller
    }

    public func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}
