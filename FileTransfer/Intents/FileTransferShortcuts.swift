import AppIntents

/// What Siri, Spotlight and the Action button offer without any setup.
struct FileTransferShortcuts: AppShortcutsProvider {
    static let shortcutTileColor: ShortcutTileColor = .blue

    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: SendClipboardIntent(),
            phrases: [
                "Send my clipboard with \(.applicationName)",
                "Send my clipboard to \(\.$device) with \(.applicationName)",
            ],
            shortTitle: "Send Clipboard",
            systemImageName: "doc.on.clipboard"
        )
        AppShortcut(
            intent: SendLatestPhotoIntent(),
            phrases: [
                "Send my latest photo with \(.applicationName)",
                "Send my latest photo to \(\.$device) with \(.applicationName)",
            ],
            shortTitle: "Send Latest Photo",
            systemImageName: "photo"
        )
        AppShortcut(
            intent: OpenBrowserAccessIntent(),
            phrases: ["Share in a browser with \(.applicationName)"],
            shortTitle: "Share in a Browser",
            systemImageName: "qrcode"
        )
    }
}
