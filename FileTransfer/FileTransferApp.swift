import DataExchange
import SwiftUI

@main
struct FileTransferApp: App {
    // Background URLSession wake events arrive only via a UIApplicationDelegate.
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    /// Unit tests run inside this app as their host. Booting the real UI and
    /// transfer stack there (connections, the upload server, StoreKit) competes
    /// with the tests for the main actor and made timing-based tests flaky.
    private static let isHostingUnitTests =
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    init() {
        if !Self.isHostingUnitTests { LeftoverFiles.remove() }
    }

    var body: some Scene {
        WindowGroup {
            if Self.isHostingUnitTests {
                Color.clear
            } else {
                RootView()
            }
        }
    }
}
