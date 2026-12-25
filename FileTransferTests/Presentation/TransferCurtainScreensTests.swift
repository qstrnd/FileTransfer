import QuickLook
import Testing
import UIKit
@testable import FileTransfer

/// What the curtain does with the screens above it when something is shared to
/// the app, also from the app itself.
@MainActor
@Suite(.serialized, .exclusiveScreen)
struct TransferCurtainScreensTests {
    private func poll(until condition: () -> Bool) async -> Bool {
        for _ in 0..<500 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }

    private func withCurtain(_ body: (TransferCurtainViewController) async throws -> Void) async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let curtain = TransferCurtainViewController()
        window.rootViewController = curtain
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        try await body(curtain)
    }

    private func show(_ screen: UIViewController, over presenter: UIViewController) async {
        await withCheckedContinuation { done in presenter.present(screen, animated: false) { done.resume() } }
    }

    private func viewer() -> UIViewController {
        HistoryViewerScreen(rootViewController: HistoryViewerController(
            urls: [URL(fileURLWithPath: "/tmp/a.jpg")], index: 0, firstImage: nil, showsGrid: false,
            gate: HistoryThumbnailService(), saving: nil, showsLivePreview: false
        ))
    }

    @Test func aShareClosesTheViewerAndWhatIsOnIt() async throws {
        try await withCurtain { curtain in
            let viewer = viewer()
            await show(viewer, over: curtain)
            await show(UIAlertController(title: "Share", message: nil, preferredStyle: .alert), over: viewer)
            curtain.makeWay(forShared: UUID())
            #expect(await poll { curtain.presentedViewController == nil })
        }
    }

    /// The share sheet closes by itself at the same moment.
    @Test func aShareClosesTheViewerWhileItsShareSheetIsClosing() async throws {
        try await withCurtain { curtain in
            let viewer = viewer()
            await show(viewer, over: curtain)
            await show(UIAlertController(title: "Share", message: nil, preferredStyle: .alert), over: viewer)
            viewer.dismiss(animated: true)
            curtain.makeWay(forShared: UUID())
            #expect(await poll { curtain.presentedViewController == nil })
        }
    }

    /// Such as the ad network's consent form.
    @Test func otherScreensStay() async throws {
        try await withCurtain { curtain in
            let other = UIViewController()
            await show(other, over: curtain)
            curtain.makeWay(forShared: UUID())
            for _ in 0..<50 { try? await Task.sleep(for: .milliseconds(10)) }
            #expect(curtain.presentedViewController === other && !other.isBeingDismissed)
        }
    }
}
