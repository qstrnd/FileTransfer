import XCTest

/// App Store screenshots, taken by `fastlane snapshot` (see fastlane/Snapfile)
/// in every app language on the App Store's required device sizes.
///
/// Each screenshot launches the app in a scenario (`-FTScenario`, Debug
/// builds only): scripted devices, fixed history, no ads. Names are numbered
/// in the order the App Store shows them.
final class AppStoreScreenshots: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor func test01Connected() { capture(scenario: "connected", as: "01-connected") }
    @MainActor func test02ReceivedPhotos() { capture(scenario: "receivedPhotos", as: "02-received-photos") }
    @MainActor func test03Sending() { capture(scenario: "sending", as: "03-sending") }
    @MainActor func test04ReceivedText() { capture(scenario: "receivedText", as: "04-received-text") }
    @MainActor func test05Invitation() { capture(scenario: "invitation", as: "05-invitation") }

    @MainActor
    private func capture(scenario: String, as name: String) {
        let app = XCUIApplication()
        setupSnapshot(app)
        app.launchArguments += ["-FTScenario", scenario]
        app.launch()
        // The scenario has connected its devices and played its events.
        let settled = app.descendants(matching: .any)["scenario.settled"]
        XCTAssertTrue(settled.waitForExistence(timeout: 30), "Scenario \(scenario) never settled")
        // Alerts in their own windows fade in after that; give them a moment.
        sleep(1)
        snapshot(name, waitForLoadingIndicator: false)
    }
}
