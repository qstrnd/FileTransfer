import Foundation

/// An action with the device it sends to, as the widget's links carry it:
/// `filetransfer://start/clipboard?device=<UUID>&key=<secret>`.
///
/// Any web page can open the app's links, so a link names a device only
/// together with a key that the app shares with its widget. Without the right
/// key the device is ignored, and the user chooses in the app who gets it.
public nonisolated struct LaunchRequest: Equatable, Sendable {
    public let action: LaunchAction
    public let deviceID: UUID?

    public init(action: LaunchAction, deviceID: UUID? = nil) {
        self.action = action
        self.deviceID = deviceID
    }

    public func url(key: String?) -> URL {
        guard let deviceID, let key, action != .browser else { return action.url }
        return action.url.appending(queryItems: [
            URLQueryItem(name: "device", value: deviceID.uuidString), URLQueryItem(name: "key", value: key),
        ])
    }

    public init?(url: URL, key: String?) {
        guard let action = LaunchAction(url: url) else { return nil }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        let isFromWidget = key?.isEmpty == false && value("key") == key
        self.init(action: action, deviceID: isFromWidget ? value("device").flatMap(UUID.init) : nil)
    }
}
