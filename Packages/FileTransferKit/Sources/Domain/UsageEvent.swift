import Foundation

/// Something worth counting to see how the app is used. Each has a few fixed
/// values, never free text: no names, contents, addresses or exact sizes.
///
/// The names are what the statistics are grouped by. Renaming one starts its
/// count anew.
public nonisolated enum UsageEvent: Equatable, Sendable {
    /// The story on first launch is over. `skippedAt` is the chapter it was
    /// skipped in; nil when it was seen to the end.
    case storyEnded(skippedAt: String?)
    /// How the setup went: whether the local network could be reached.
    case networkChecked(isReachable: Bool)
    case profileCreated
    case connected(ConnectionStart)
    case browserPageOpened
    /// - Parameter system: "Windows", "Android" and so on; nil when unknown.
    case browserJoined(system: String?)
    case sendStarted(SendKind, items: Int, to: SendDestination, from: SendOrigin)
    case sendEnded(SendOutcome, bytes: Double)
    case historyChanged(HistoryRetention)
    case autoConnectChanged(AutoConnect)
    case encryptionChanged(Bool)
    case removeAdsOpened
    case removeAdsBought

    /// How a connection to a device with the app came about.
    public enum ConnectionStart: String, Sendable { case asked, accepted, automatic }
    public enum SendKind: String, Sendable { case text, link, media, files, folder }
    public enum SendDestination: String, Sendable { case app, browser, both }

    public var name: String {
        switch self {
        case .storyEnded: "Story.ended"
        case .networkChecked: "Setup.networkChecked"
        case .profileCreated: "Setup.profileCreated"
        case .connected: "Connection.made"
        case .browserPageOpened: "Browser.pageOpened"
        case .browserJoined: "Browser.joined"
        case .sendStarted: "Send.started"
        case .sendEnded: "Send.ended"
        case .historyChanged, .autoConnectChanged, .encryptionChanged: "Settings.changed"
        case .removeAdsOpened: "RemoveAds.opened"
        case .removeAdsBought: "RemoveAds.bought"
        }
    }

    public var details: [String: String] {
        switch self {
        case .storyEnded(let chapter):
            ["Story.result": chapter == nil ? "finished" : "skipped"].merging(chapter.map { ["Story.chapter": $0] } ?? [:]) { $1 }
        case .networkChecked(let isReachable): ["Setup.network": isReachable ? "reachable" : "unreachable"]
        case .connected(let start): ["Connection.start": start.rawValue]
        case .browserJoined(let system): ["Browser.system": system ?? "other"]
        case .sendStarted(let kind, let items, let destination, let origin):
            ["Send.kind": kind.rawValue, "Send.items": Self.range(ofItems: items),
             "Send.to": destination.rawValue, "Send.from": origin.rawValue]
        case .sendEnded(let outcome, let bytes): ["Send.result": outcome.rawValue, "Send.size": Self.range(ofBytes: bytes)]
        case .historyChanged(let retention):
            ["Settings.name": "history", "Settings.value": retention == .disabled ? "off" : retention == .forever ? "forever" : "\(retention.rawValue) days"]
        case .autoConnectChanged(let choice): ["Settings.name": "autoConnect", "Settings.value": choice.rawValue]
        case .encryptionChanged(let isOn): ["Settings.name": "encryption", "Settings.value": isOn ? "on" : "off"]
        case .profileCreated, .browserPageOpened, .removeAdsOpened, .removeAdsBought: [:]
        }
    }

    /// What a device does for the first time only once. Tells how many devices
    /// ever did it, without telling devices apart.
    public var milestone: String {
        switch self {
        case .connected, .browserPageOpened, .browserJoined, .profileCreated, .removeAdsOpened, .removeAdsBought, .storyEnded, .networkChecked: name
        case .sendStarted(let kind, _, _, _): "\(name).\(kind.rawValue)"
        case .sendEnded(let outcome, _): "\(name).\(outcome.rawValue)"
        case .historyChanged: "\(name).history"
        case .autoConnectChanged: "\(name).autoConnect"
        case .encryptionChanged: "\(name).encryption"
        }
    }

    static func range(ofItems count: Int) -> String {
        switch count {
        case ...1: "1"
        case ...10: "2-10"
        default: "11+"
        }
    }

    static func range(ofBytes bytes: Double) -> String {
        switch bytes {
        case ..<10_000_000: "under 10 MB"
        case ..<100_000_000: "10-100 MB"
        case ..<1_000_000_000: "100 MB-1 GB"
        default: "over 1 GB"
        }
    }
}

/// Where a send was started.
public nonisolated enum SendOrigin: String, Sendable {
    /// Chosen or written in the app.
    case app
    case clipboard
    /// Sent again from the history.
    case history
    /// Another app's share sheet.
    case shareSheet
    /// A shortcut, Siri, a widget or a control.
    case shortcut
}

public nonisolated enum SendOutcome: String, Sendable { case sent, failed, cancelled }
