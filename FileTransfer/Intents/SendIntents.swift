import AppIntents
import ShareHandoff
import UIKit
import UniformTypeIdentifiers

// Each one copies what it sends into the inbox the share extension uses, for
// the app to send. The app opens for that: only there can devices connect.

struct SendClipboardIntent: AppIntent {
    static let title: LocalizedStringResource = "Send Clipboard"
    static let description = IntentDescription("Sends what’s on the clipboard to a device nearby.")
    static let openAppWhenRun = true

    @Parameter(title: "Device", description: "Leave empty to choose in the app.")
    var device: DeviceEntity?

    static var parameterSummary: some ParameterSummary { Summary("Send the clipboard to \(\.$device)") }

    @MainActor
    func perform() async throws -> some IntentResult {
        try await SendIntentInbox.leaveClipboard(for: device)
        return .result()
    }
}

struct SendLatestPhotoIntent: AppIntent {
    static let title: LocalizedStringResource = "Send Latest Photo"
    static let description = IntentDescription("Sends the newest photo or video in your library to a device nearby.")
    static let openAppWhenRun = true

    @Parameter(title: "Device", description: "Leave empty to choose in the app.")
    var device: DeviceEntity?

    static var parameterSummary: some ParameterSummary { Summary("Send the latest photo to \(\.$device)") }

    @MainActor
    func perform() async throws -> some IntentResult {
        try await SendIntentInbox.leaveLatestPhoto(for: device)
        return .result()
    }
}

struct SendFilesIntent: AppIntent {
    static let title: LocalizedStringResource = "Send Files"
    static let description = IntentDescription("Sends photos, videos or documents to a device nearby.")
    static let openAppWhenRun = true

    @Parameter(title: "Files", supportedContentTypes: [.item])
    var files: [IntentFile]

    @Parameter(title: "Device", description: "Leave empty to choose in the app.")
    var device: DeviceEntity?

    static var parameterSummary: some ParameterSummary { Summary("Send \(\.$files) to \(\.$device)") }

    @MainActor
    func perform() async throws -> some IntentResult {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Intent-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var providers: [NSItemProvider] = []
        for (index, file) in files.enumerated() {
            if let url = file.fileURL, let provider = NSItemProvider(file: url, named: file.filename) {
                providers.append(provider)
            } else {
                // Two files may have the same name.
                let own = folder.appendingPathComponent("\(index)", isDirectory: true)
                try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
                let url = own.appendingPathComponent((file.filename as NSString).lastPathComponent)
                try file.data.write(to: url)
                if let provider = NSItemProvider(file: url) { providers.append(provider) }
            }
        }
        try await SendIntentInbox.leave(providers, for: device)
        return .result()
    }
}

struct SendTextIntent: AppIntent {
    static let title: LocalizedStringResource = "Send Text"
    static let description = IntentDescription("Sends a text or a link to a device nearby.")
    static let openAppWhenRun = true

    @Parameter(title: "Text", inputOptions: String.IntentInputOptions(multiline: true))
    var text: String

    @Parameter(title: "Device", description: "Leave empty to choose in the app.")
    var device: DeviceEntity?

    static var parameterSummary: some ParameterSummary { Summary("Send \(\.$text) to \(\.$device)") }

    @MainActor
    func perform() async throws -> some IntentResult {
        try await SendIntentInbox.leave([NSItemProvider(object: text as NSString)], for: device)
        return .result()
    }
}

struct OpenBrowserAccessIntent: AppIntent {
    static let title: LocalizedStringResource = "Share in a Browser"
    static let description = IntentDescription("Shows the QR code that opens FileTransfer in the browser of a device without the app.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        LaunchActionInbox.start(.browser)
        return .result()
    }
}

enum SendIntentError: Error, CustomLocalizedStringResourceConvertible {
    case emptyClipboard, pasteNotAllowed, noPhotos, photosNotAllowed

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .emptyClipboard: "There’s nothing on the clipboard to send."
        case .pasteNotAllowed: "FileTransfer wasn’t allowed to paste, so there’s nothing to send."
        case .noPhotos: "There’s no photo to send."
        case .photosNotAllowed: "FileTransfer isn’t allowed to see your photos. You can change this in Settings."
        }
    }
}

/// Where the intents leave things for the app, which runs in the same process.
@MainActor
enum SendIntentInbox {
    /// Set by the app.
    static var onArrival: () -> Void = {}

    static func leaveClipboard(for device: DeviceEntity? = nil) async throws {
        await AppActivity.untilActive()
        let providers = UIPasteboard.general.itemProviders
        do {
            try await leave(providers, for: device)
        } catch ShareHandoffError.empty {
            // Counting the items needs no permission; reading them does.
            throw UIPasteboard.general.numberOfItems == 0 ? SendIntentError.emptyClipboard : .pasteNotAllowed
        }
    }

    static func leaveLatestPhoto(for device: DeviceEntity? = nil) async throws {
        await AppActivity.untilActive()
        let photo = try await LatestPhotoLoader.load()
        defer { try? FileManager.default.removeItem(at: photo.deletingLastPathComponent()) }
        guard let provider = NSItemProvider(file: photo) else { throw SendIntentError.noPhotos }
        try await leave([provider], for: device)
    }

    static func leave(_ providers: [NSItemProvider], for device: DeviceEntity?) async throws {
        guard let store = AppGroupShareHandoffStore() else { throw ShareHandoffError.containerUnavailable }
        _ = try await SharedItemImporter(store: store).importItems(
            from: providers, for: device.map { ShareRecipient(deviceID: $0.id, displayName: $0.name) })
        onArrival()
    }
}

/// The clipboard and the question for photo access need the app in front, and
/// the system runs an intent while it's still on its way there.
@MainActor
enum AppActivity {
    static func untilActive() async {
        for _ in 0..<50 where UIApplication.shared.applicationState != .active {
            try? await Task.sleep(for: .milliseconds(100))
        }
    }
}
