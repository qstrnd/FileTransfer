import AppIntents
import ShareHandoff

// Compiled into the app and the widget extension: the system shows the button
// in the extension and, because the app opens for it, runs it in the app.
// The Shortcuts app has the app's own actions, so these stay hidden there.

struct StartClipboardIntent: AppIntent {
    static let title: LocalizedStringResource = "Send Clipboard"
    static let isDiscoverable = false
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        LaunchActionInbox.start(.clipboard)
        return .result()
    }
}

struct StartLatestPhotoIntent: AppIntent {
    static let title: LocalizedStringResource = "Send Latest Photo"
    static let isDiscoverable = false
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        LaunchActionInbox.start(.latestPhoto)
        return .result()
    }
}

struct StartBrowserIntent: AppIntent {
    static let title: LocalizedStringResource = "Share in a Browser"
    static let isDiscoverable = false
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        LaunchActionInbox.start(.browser)
        return .result()
    }
}
