import AppIntents
import SwiftUI
import WidgetKit

// Buttons for Control Center, the Lock Screen and the Action button.

struct ClipboardControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.qstrnd.FileTransfer.control.clipboard") {
            ControlWidgetButton(action: StartClipboardIntent()) { Label("Send Clipboard", systemImage: "doc.on.clipboard") }
        }
        .displayName("Send Clipboard")
        .description("Opens FileTransfer with what’s on the clipboard, ready to send.")
    }
}

struct LatestPhotoControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.qstrnd.FileTransfer.control.latestPhoto") {
            ControlWidgetButton(action: StartLatestPhotoIntent()) { Label("Send Latest Photo", systemImage: "photo") }
        }
        .displayName("Send Latest Photo")
        .description("Opens FileTransfer with your newest photo, ready to send.")
    }
}

struct BrowserControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.qstrnd.FileTransfer.control.browser") {
            ControlWidgetButton(action: StartBrowserIntent()) { Label("Share in a Browser", systemImage: "qrcode") }
        }
        .displayName("Share in a Browser")
        .description("Shows the QR code for devices without the app.")
    }
}
