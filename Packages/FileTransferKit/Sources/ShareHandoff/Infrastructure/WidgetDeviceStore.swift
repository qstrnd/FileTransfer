import Foundation

/// What the app shares with its widget through the App Group: the devices to
/// offer, and the key that proves a link comes from the widget.
public nonisolated struct WidgetDeviceStore {
    public static let widgetKind = "com.qstrnd.FileTransfer.send"

    private static let devicesKey = "widget.devices"
    private static let linkKeyKey = "widget.linkKey"
    private let defaults: UserDefaults

    public init(defaults: UserDefaults) { self.defaults = defaults }

    /// Nil when the target lacks the App Group entitlement.
    public init?(appGroup: String = ShareHandoffLink.appGroupIdentifier) {
        guard FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) != nil,
              let defaults = UserDefaults(suiteName: appGroup) else { return nil }
        self.init(defaults: defaults)
    }

    public var devices: [WidgetDevice] {
        defaults.data(forKey: Self.devicesKey).flatMap { try? JSONDecoder().decode([WidgetDevice].self, from: $0) } ?? []
    }

    /// Made by the app the first time it shares devices.
    public var linkKey: String? { defaults.string(forKey: Self.linkKeyKey) }

    /// Returns whether the widget has something new to show.
    public func share(_ devices: [WidgetDevice]) -> Bool {
        let needsKey = linkKey == nil
        // Random UUIDs come from the system's secure generator.
        if needsKey { defaults.set(UUID().uuidString + UUID().uuidString, forKey: Self.linkKeyKey) }
        guard needsKey || devices != self.devices else { return false }
        defaults.set(try? JSONEncoder().encode(devices), forKey: Self.devicesKey)
        return true
    }
}
