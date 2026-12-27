import SnapshotTesting
import UIKit
import XCTest

/// Snapshots of every scenario on iPhone Duo, closed (outer screen), half
/// open and open (inner screen).
///
/// The hinge can only be moved from a UI test (`XCUIDevice.shared.hinge`), so
/// unlike `ScreenSnapshotTests` these launch the app and capture the screen.
/// They run only on the pinned "FileTransfer Snapshots Duo" simulator (iOS
/// 27.3), via `scripts/snapshots.sh`, which also pins the status bar to 9:41.
/// `scripts/snapshots.sh --record` re-records them.
final class DuoSnapshotTests: XCTestCase {
    /// Every `AppScenario.ID` (the UI test target can't see the app's types).
    private static let scenarios = [
        "storyFind", "storyConnect", "storySend", "storyBrowser", "storyPermissions", "permissions", "feedback", "feedbackFull", "feedbackWaiting", "feedbackSent",
        "onboarding", "searching", "nearby", "connected",
        "receivedText", "receivedLink", "receivedPhotos", "invitation", "knownDevices", "connecting", "sending", "sendingPaused", "disconnecting", "sendingSeveral",
        "quickResend", "historyOff", "sharedItems", "sharedItemsWaiting", "browserAccess", "browserVisitor", "browserManage", "advertisement", "viewer",
        "receivedFolder", "folder",
    ]

    private enum Posture: String {
        case closed, halfOpen, open

        /// Radians; half open is the 130° the Simulator uses for it.
        var angle: CGFloat {
            switch self {
            case .closed: 0
            case .halfOpen: 130 * .pi / 180
            case .open: .pi
            }
        }

        /// Closed shows the narrow outer screen, otherwise the wide inner one.
        func matches(_ size: CGSize) -> Bool {
            self == .closed ? size.width < size.height : size.width > size.height
        }
    }

    override func setUpWithError() throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(
            (environment["SIMULATOR_DEVICE_NAME"] ?? "").hasSuffix("FileTransfer Snapshots Duo")
                && environment["SIMULATOR_RUNTIME_VERSION"] == "27.3",
            "Duo snapshots run only on the FileTransfer Snapshots Duo simulator (iOS 27.3)"
        )
        // The scenario history reaches 95 minutes back and the inner screen
        // groups it by day; shortly after midnight part of it shows as Yesterday.
        let now = Calendar.current.dateComponents([.hour, .minute], from: .now)
        // A failure, not a skip: scripts/snapshots.sh reads a skip as the
        // wrong simulator.
        if (now.hour ?? 0) * 60 + (now.minute ?? 0) < 120 {
            throw NSError(domain: "DuoSnapshotTests", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Snapshots can't be compared between 00:00 and 02:00: the scenario history would cross midnight",
            ])
        }
        continueAfterFailure = true
    }

    override func invokeTest() {
        let record: SnapshotTestingConfiguration.Record =
            ProcessInfo.processInfo.environment["SNAPSHOT_RECORD"].flatMap { .init(rawValue: $0) } ?? .missing
        withSnapshotTesting(record: record) { super.invokeTest() }
    }

    @MainActor func testClosed() throws { try captureAll(.closed) }
    @MainActor func testHalfOpen() throws { try captureAll(.halfOpen) }
    @MainActor func testOpen() throws { try captureAll(.open) }

    @MainActor
    private func captureAll(_ posture: Posture, filePath: StaticString = #filePath) throws {
        let hinge = try XCTUnwrap(XCUIDevice.shared.hinge, "This simulator has no hinge")
        defer { hinge.angle = .pi }
        for scenario in Self.scenarios {
            // Set the hinge first, so the app starts on the right screen
            // instead of animating across.
            hinge.angle = posture.angle
            // Anything on it, even synced from the Mac, lights the Pasteboard button.
            UIPasteboard.general.items = []
            let app = XCUIApplication()
            app.launchArguments += ["-FTScenario", scenario]
            app.launch()

            let settled = app.descendants(matching: .any)["scenario.settled"]
            guard settled.waitForExistence(timeout: 30) else {
                XCTFail("\(scenario) never settled on \(posture.rawValue)")
                continue
            }
            guard let image = stableScreenshot(posture) else {
                XCTFail("\(scenario) kept changing on \(posture.rawValue)")
                continue
            }
            assertSnapshot(
                of: image,
                as: .image(precision: 0.995, perceptualPrecision: 0.98),
                named: "duo-\(posture.rawValue)",
                file: filePath,
                testName: scenario
            )
            app.terminate()
        }
    }

    /// The screen once it's on the right display and four captures in a row
    /// match (alerts have finished fading in). Two aren't enough: a sheet's
    /// last pixel of movement can take longer. Counted tries, not a clock.
    @MainActor
    private func stableScreenshot(_ posture: Posture) -> UIImage? {
        var previous: Data?
        var matches = 1
        for _ in 0..<40 {
            let image = Self.normalized(XCUIScreen.main.screenshot().image)
            guard posture.matches(image.size) else {
                usleep(250_000)
                continue
            }
            let data = image.pngData()
            matches = data != nil && data == previous ? matches + 1 : 1
            if matches == 4 { return image }
            previous = data
            usleep(250_000)
        }
        return nil
    }

    /// 1× (references stay small) and plain sRGB, so the PNG reference and a
    /// fresh capture compare without color conversion noise.
    private static func normalized(_ image: UIImage) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        format.opaque = true
        return UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: image.size))
        }
    }
}
