import Foundation

public nonisolated struct Peer: Sendable, Identifiable, Hashable, Codable {
    public let displayName: String
    /// The device's stable ID. Nil for a device known only by name, such as
    /// one in an old history record.
    public let deviceID: UUID?
    /// Fingerprint of the key this device proved it holds (on a connection),
    /// or must prove (when connecting to a known one). Nil when only discovered:
    /// the ID anyone can announce, the key nobody else has.
    public let keyFingerprint: String?

    /// Two devices can share a name, and one device can change its name, so
    /// the device ID decides. The name stands in when there is no ID.
    public nonisolated var id: String { deviceID?.uuidString ?? displayName }

    public nonisolated static func == (lhs: Peer, rhs: Peer) -> Bool { lhs.id == rhs.id }
    public nonisolated func hash(into hasher: inout Hasher) { hasher.combine(id) }

    public nonisolated init(displayName: String, deviceID: UUID? = nil, keyFingerprint: String? = nil) {
        self.displayName = displayName
        self.deviceID = deviceID
        self.keyFingerprint = keyFingerprint
    }
}

// MARK: - Display name parsing

nonisolated extension Peer {
    /// Leading grapheme cluster (emoji) from "🐟 Fantastic Fish" → "🐟"
    public nonisolated var emojiComponent: String {
        displayName.isEmpty ? "?" : String(displayName.prefix(1))
    }

    /// Everything after the first space: "🐟 Fantastic Fish" → "Fantastic Fish"
    public nonisolated var nameComponent: String {
        guard let space = displayName.firstIndex(of: " ") else { return displayName }
        return String(displayName[displayName.index(after: space)...])
    }

    /// Splits any "🐟 Fantastic Fish"-formatted string into (emoji, name).
    /// Used when a peer is known only by their display-name string rather than a `Peer` value.
    public static func parseDisplayName(_ raw: String) -> (emoji: String, name: String) {
        let emoji = raw.isEmpty ? "?" : String(raw.prefix(1))
        guard let space = raw.firstIndex(of: " ") else { return (emoji, raw) }
        return (emoji, String(raw[raw.index(after: space)...]))
    }
}
