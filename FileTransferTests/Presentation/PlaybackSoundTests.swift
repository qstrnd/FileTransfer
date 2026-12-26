import AVKit
@testable import Domain
@testable import FileTransfer
import Testing
@testable import TransferFeature
import UIKit

/// One test, since the audio session is shared by the whole app.
@MainActor
@Suite(.exclusiveScreen)
struct PlaybackSoundTests {
    private struct NoThumbnails: HistoryThumbnailGate {
        func thumbnail(for url: URL) async -> Data? { nil }
        func prefetch(_ urls: [URL]) {}
    }

    private func wait(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<1000 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }

    @Test func aVideoIgnoresSilentModeUntilItsPlayerCloses() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let viewer = HistoryViewerController(
            urls: [URL(fileURLWithPath: "/tmp/none.mov")], index: 0, gate: NoThumbnails(), saving: nil, showsLivePreview: false)
        window.rootViewController = UINavigationController(rootViewController: viewer)
        window.isHidden = false
        defer { window.isHidden = true }
        window.layoutIfNeeded()

        let session = AVAudioSession.sharedInstance()
        viewer.playButton.sendActions(for: .primaryActionTriggered)
        #expect(await wait { viewer.presentedViewController is AVPlayerViewController && viewer.transitionCoordinator == nil })
        #expect(session.category == .playback)

        viewer.dismiss(animated: false)
        #expect(await wait { session.category == .soloAmbient })
    }
}
