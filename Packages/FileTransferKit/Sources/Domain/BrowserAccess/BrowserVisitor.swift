import Foundation

/// Someone using this device's web page. Shown as a device bubble, so it has
/// a name and an emoji like any other peer.
public nonisolated struct BrowserVisitor: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let emoji: String
    public let name: String
    public let browser: BrowserDescription

    public init(id: UUID, emoji: String, name: String, browser: BrowserDescription) {
        self.id = id
        self.emoji = emoji
        self.name = name
        self.browser = browser
    }

    public var displayName: String { "\(emoji) \(name)" }
    public var peer: Peer { Peer(displayName: displayName, deviceID: id) }
}

/// Which browser and system a visitor uses, read from its User-Agent header.
/// Only a label: a browser can claim to be any other.
public nonisolated struct BrowserDescription: Equatable, Sendable {
    /// Nil when the browser isn't one we recognize.
    public let browser: String?
    public let system: String?

    public init(browser: String?, system: String?) {
        self.browser = browser
        self.system = system
    }

    /// An iPad's browser claims to be a Mac's; only its touch screen gives it away.
    public init(userAgent: String, hasTouch: Bool = false) {
        // Order matters: Edge, Opera and Samsung Internet also say "Chrome",
        // and nearly everything says "Safari".
        let browsers = [
            ("Edg", "Edge"), ("OPR/", "Opera"), ("SamsungBrowser", "Samsung Internet"),
            ("Firefox", "Firefox"), ("FxiOS", "Firefox"),
            ("CriOS", "Chrome"), ("Chrome", "Chrome"), ("Safari", "Safari"),
        ]
        let systems = [
            ("Android", "Android"), ("iPhone", "iPhone"), ("iPad", "iPad"),
            ("Windows", "Windows"), ("CrOS", "ChromeOS"), ("Macintosh", "Mac"), ("Linux", "Linux"),
        ]
        browser = browsers.first { userAgent.contains($0.0) }?.1
        let claimed = systems.first { userAgent.contains($0.0) }?.1
        system = claimed == "Mac" && hasTouch ? "iPad" : claimed
    }
}
