import ShareHandoff
import SwiftUI
import UIKit

/// Entry point of the share extension (`NSExtensionPrincipalClass`) and its
/// composition root.
///
/// An extension can't hold a connection, so it only copies the items
/// into the App Group inbox, opens the app with a share link and closes. If
/// the app can't be opened from here, the items wait in the inbox and the app
/// offers them the next time it comes to the foreground.
@objc(ShareViewController)
final class ShareViewController: UIViewController {
    private let model = ShareExtensionModel()

    override func viewDidLoad() {
        super.viewDidLoad()
        let host = UIHostingController(rootView: ShareExtensionView(model: model, onClose: { [weak self] in
            self?.finish()
        }))
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        host.didMove(toParent: self)
        Task { await importAndHandOff() }
    }

    private func importAndHandOff() async {
        guard let store = AppGroupShareHandoffStore() else {
            model.state = .failed
            return
        }
        let items = extensionContext?.inputItems.compactMap { $0 as? NSExtensionItem } ?? []
        do {
            let id = try await SharedItemImporter(store: store).importItems(from: items.flatMap { $0.attachments ?? [] })
            if await openApp(ShareHandoffLink.url(for: id)) {
                finish()
            } else {
                // The items wait in the inbox; the app offers them when it
                // next comes to the front.
                model.state = .saved
            }
        } catch {
            model.state = .failed
        }
    }

    /// Extensions have no `UIApplication.shared`; the application is reached
    /// through the responder chain instead. Not public API for share
    /// extensions, so the result decides: false keeps the extension open with
    /// "Ready to send".
    private func openApp(_ url: URL) async -> Bool {
        var responder: UIResponder? = self
        while let current = responder {
            if let application = current as? UIApplication {
                return await application.open(url, options: [:])
            }
            responder = current.next
        }
        return false
    }

    private func finish() {
        extensionContext?.completeRequest(returningItems: nil)
    }
}
