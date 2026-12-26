import Foundation

/// What a widget or a Control Center button starts in the app.
///
/// It never names a device: any web page can open such a link too, so the user
/// always chooses in the app who gets it.
public nonisolated enum LaunchAction: String, CaseIterable, Sendable {
    case clipboard, latestPhoto, browser

    static let host = "start"

    /// `filetransfer://start/clipboard`
    public var url: URL {
        URL(string: "\(ShareHandoffLink.scheme)://\(Self.host)/\(rawValue)")!
    }

    public init?(url: URL) {
        guard url.scheme?.lowercased() == ShareHandoffLink.scheme, url.host?.lowercased() == Self.host else { return nil }
        self.init(rawValue: url.lastPathComponent)
    }
}

/// Where a Control Center button leaves its action for the app. The system may
/// run it before the app is ready, so it waits for a handler.
public enum LaunchActionInbox {
    private static var waiting: LaunchAction?

    /// Set by the app.
    public static var handler: ((LaunchAction) -> Void)? {
        didSet {
            guard let handler, let action = waiting else { return }
            waiting = nil
            handler(action)
        }
    }

    public static func start(_ action: LaunchAction) {
        if let handler { handler(action) } else { waiting = action }
    }
}
