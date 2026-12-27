@testable import Domain
@testable import FileTransfer
import QuickLook
import Testing
@testable import TransferFeature
import UIKit

/// What happens to the screens above the app when something is shared to it,
/// also from the app itself.
@MainActor
@Suite(.serialized, .exclusiveScreen)
struct OpenScreensTests {
    private func poll(until condition: () -> Bool) async -> Bool {
        // Plenty: a busy machine needs several seconds to present a screen.
        for _ in 0..<3000 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }

    private func withCurtain(_ body: (TransferCurtainViewController) async throws -> Void) async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        // On a simulator that has just started, the app may not be in front
        // yet, and UIKit doesn't finish presenting anything until it is.
        try #require(await poll { scene.activationState == .foregroundActive }, "The test app never came to the front")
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

    private func show(_ screen: UIViewController, over presenter: UIViewController) async throws {
        // On a busy machine the presenter may still be on its way into the
        // window. UIKit then refuses, and never calls a completion.
        try #require(await poll { presenter.viewIfLoaded?.window != nil && !presenter.isBeingPresented }, "The presenter never got into the window")
        try #require(await poll {
            // Also refused, without a word, while another screen is still on its way.
            if screen.presentingViewController == nil { presenter.present(screen, animated: false) }
            return screen.viewIfLoaded?.window != nil && !screen.isBeingPresented
        }, "The screen never appeared")
    }

    private func viewer() -> UIViewController {
        let screen = HistoryViewerScreen(rootViewController: HistoryViewerController(
            urls: [URL(fileURLWithPath: "/tmp/a.jpg")], index: 0, firstImage: nil, showsGrid: false,
            gate: HistoryThumbnailService(), saving: nil, showsLivePreview: false
        ))
        // Takes the curtain out of its window, as in the app.
        screen.modalPresentationStyle = .fullScreen
        return screen
    }

    @Test func aShareClosesTheViewerAndWhatIsOnIt() async throws {
        try await withCurtain { curtain in
            let viewer = viewer()
            try await show(viewer, over: curtain)
            try await show(UIAlertController(title: "Share", message: nil, preferredStyle: .alert), over: viewer)
            let closing = OpenScreens.closeForSharedItems()
            #expect(await poll { curtain.presentedViewController == nil })
            // Otherwise it closes what the next test opens.
            await closing.value
        }
    }

    /// The share sheet closes by itself at the same moment.
    @Test func aShareClosesTheViewerWhileItsShareSheetIsClosing() async throws {
        try await withCurtain { curtain in
            let viewer = viewer()
            try await show(viewer, over: curtain)
            try await show(UIAlertController(title: "Share", message: nil, preferredStyle: .alert), over: viewer)
            viewer.dismiss(animated: true)
            let closing = OpenScreens.closeForSharedItems()
            #expect(await poll { curtain.presentedViewController == nil })
            // Otherwise it closes what the next test opens.
            await closing.value
        }
    }

    /// Such as the ad network's consent form.
    @Test func otherScreensStay() async throws {
        try await withCurtain { curtain in
            let other = UIViewController()
            try await show(other, over: curtain)
            OpenScreens.closeForSharedItems()
            for _ in 0..<50 { try? await Task.sleep(for: .milliseconds(10)) }
            #expect(curtain.presentedViewController === other && !other.isBeingDismissed)
        }
    }
}
