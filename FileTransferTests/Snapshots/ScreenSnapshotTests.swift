@testable import FileTransfer
import SnapshotTesting
import SwiftUI
import Testing
@testable import TransferFeature
import UIKit

/// Snapshots of whole screens, one per app scenario (see `AppScenario`).
///
/// Reference images only match on the simulator they were recorded on, so
/// these run only on the pinned "FileTransfer Snapshots" simulator (iPhone 17
/// Pro, iOS 27.3) and are skipped anywhere else, CI included. Run them with
/// `scripts/snapshots.sh`; `scripts/snapshots.sh --record` re-records.
@MainActor
@Suite(
    .serialized,
    .exclusiveScreen,
    .enabled(if: SnapshotDevice.isPinned, "Snapshots run only on the \(SnapshotDevice.name) simulator"),
    .snapshots(record: SnapshotDevice.recordMode)
)
struct ScreenSnapshotTests {
    /// All but the two with a system dialog, which opens a window that `render`
    /// draws as solid black. `DuoSnapshotTests` captures the real screen and
    /// covers them.
    @Test(arguments: AppScenario.ID.allCases.filter { ![.quickResend, .historyOff].contains($0) })
    func light(_ scenario: AppScenario.ID) async throws {
        try await assertScreen(scenario, style: .light)
    }

    @Test(arguments: [AppScenario.ID.storyFind, .storyConnect, .storySend, .storyBrowser, .storyPermissions, .permissions, .feedback, .feedbackFull, .feedbackWaiting, .feedbackSent, .nearby, .connected, .knownDevices, .receivedText, .receivedLink, .sending, .sendingPaused, .sendingSeveral, .sharedItems, .sharedItemsWaiting, .browserAccess, .browserVisitor, .browserManage, .advertisement, .viewer, .receivedFolder, .folder])
    func dark(_ scenario: AppScenario.ID) async throws {
        try await assertScreen(scenario, style: .dark)
    }

    /// All items of the transfer that's open.
    @Test(arguments: [UIUserInterfaceStyle.light, .dark])
    func viewerGrid(_ style: UIUserInterfaceStyle) async throws {
        try await assertScreen(.viewer, style: style, named: "viewer-grid") { curtain in
            let screen = try #require(curtain.presentedViewController as? UINavigationController)
            try #require(screen.viewControllers.first as? HistoryViewerController).showGrid(true)
        }
    }

    /// With the history open there's no room above it: the ad moves to the
    /// bottom of the screen, and the list's last row scrolls clear of it.
    @Test(arguments: [UIUserInterfaceStyle.light, .dark])
    func openHistoryWithAd(_ style: UIUserInterfaceStyle) async throws {
        try await assertScreen(.advertisement, style: style, named: "advertisement-open") { curtain in
            curtain.setOffset(curtain.expandedOffset, animated: true)
        }
    }

    @Test func openHistoryScrolledToTheEndWithAd() async throws {
        try await assertScreen(.advertisement, style: .light, named: "advertisement-open-end") { curtain in
            curtain.setOffset(curtain.expandedOffset, animated: true)
            await poll(times: 100)
            let list = curtain.collectionView
            for _ in 0..<3 {   // row heights are estimates until shown
                list.layoutIfNeeded()
                list.contentOffset.y = list.contentSize.height + list.adjustedContentInset.bottom - list.bounds.height
            }
        }
    }

    /// Closing the history puts the ad back where it was.
    @Test func closedHistoryLooksAsBefore() async throws {
        try await assertScreen(.advertisement, style: .light) { curtain in
            curtain.setOffset(curtain.expandedOffset, animated: true)
            await poll(times: 100)
            curtain.setOffset(curtain.collapsedOffset, animated: true)
        }
    }

    // MARK: - Rendering

    private func assertScreen(
        _ id: AppScenario.ID, style: UIUserInterfaceStyle, named name: String? = nil,
        then change: ((TransferCurtainViewController) async throws -> Void)? = nil,
        fileID: StaticString = #fileID, filePath: StaticString = #filePath,
        testName: String = #function, line: UInt = #line, column: UInt = #column
    ) async throws {
        // Scenario history reaches 95 minutes back and the screen groups it
        // by day; shortly after midnight part of it would show as Yesterday.
        let minutesSinceMidnight = Calendar.current.dateComponents([.hour, .minute], from: .now)
        try #require(
            (minutesSinceMidnight.hour ?? 0) * 60 + (minutesSinceMidnight.minute ?? 0) >= 120,
            "Snapshots can't be compared between 00:00 and 02:00: the scenario history would cross midnight"
        )
        let scene = try #require(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first,
            "The test host has no window scene"
        )
        // UIKit animations (alert windows fading in, progress bars) off, so
        // every view is captured at its final frame.
        UIView.setAnimationsEnabled(false)
        // The Pasteboard button is dimmed when there's nothing to paste, and
        // a restarted simulator has nothing.
        UIPasteboard.general.string = "FileTransfer"
        defer { UIView.setAnimationsEnabled(true) }
        let coordinator = AppCoordinator(scenario: AppScenario(id: id, language: "en"))
        let window = UIWindow(windowScene: scene)
        window.overrideUserInterfaceStyle = style
        window.rootViewController = UIHostingController(rootView: RootView(coordinator: coordinator))
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        // Wait for the script (connections, incoming events), then for
        // thumbnails and layout to settle. Counted polls, not a clock.
        await poll(until: { coordinator.scenarioWorld?.isSettled ?? true || coordinator.searchViewModel == nil })
        await poll(times: 150)
        if let change {
            let root = try #require(window.rootViewController)
            try await change(#require(Self.curtain(in: root)))
            await poll(times: 100)
        }

        let image = Self.render(scene)
        assertSnapshot(
            of: image,
            as: .image(precision: 0.995, perceptualPrecision: 0.98),
            named: style == .dark ? "dark" : "light",
            fileID: fileID, file: filePath, testName: name ?? "\(id.rawValue)", line: line, column: column
        )
    }

    private static func curtain(in controller: UIViewController) -> TransferCurtainViewController? {
        controller as? TransferCurtainViewController ?? controller.children.lazy.compactMap(curtain).first
    }

    /// Every visible window of the scene, bottom to top, so alerts and toasts
    /// shown in their own windows are part of the image.
    private static func render(_ scene: UIWindowScene) -> UIImage {
        let bounds = scene.screen.bounds
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        // Standard sRGB, opaque: the same pixels the PNG reference stores, so
        // no color conversion noise in the comparison.
        format.preferredRange = .standard
        format.opaque = true
        return UIGraphicsImageRenderer(bounds: bounds, format: format).image { _ in
            for window in scene.windows.filter({ !$0.isHidden }).sorted(by: { $0.windowLevel < $1.windowLevel }) {
                window.drawHierarchy(in: window.frame, afterScreenUpdates: true)
            }
        }
    }

    private func poll(until condition: () -> Bool = { false }, times: Int = 300) async {
        var count = 0
        while !condition(), count < times {
            count += 1
            try? await Task.sleep(for: .milliseconds(20))
        }
    }
}

enum SnapshotDevice {
    static let name = "FileTransfer Snapshots"
    static let osVersion = "27.3"

    /// Also true on Xcode's clones of it ("Clone 1 of FileTransfer Snapshots").
    static var isPinned: Bool {
        let environment = ProcessInfo.processInfo.environment
        return (environment["SIMULATOR_DEVICE_NAME"] ?? "").hasSuffix(name)
            && environment["SIMULATOR_RUNTIME_VERSION"] == osVersion
    }

    /// `scripts/snapshots.sh` sets SNAPSHOT_RECORD: "all" for `--record`,
    /// "failed" for `--record-changed`.
    static var recordMode: SnapshotTestingConfiguration.Record {
        ProcessInfo.processInfo.environment["SNAPSHOT_RECORD"].flatMap { .init(rawValue: $0) } ?? .missing
    }
}
