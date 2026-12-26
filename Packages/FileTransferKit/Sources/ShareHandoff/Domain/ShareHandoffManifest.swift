import Foundation

// Compiled into both the app and the share extension (the `ShareHandoff`
// folder belongs to both targets). Foundation only, like any Domain code.

/// What the share extension leaves in the App Group for the app to send:
/// one folder per share, holding the copied files and this manifest.
///
/// The extension writes the manifest last, so a folder without one is a share
/// still being written (or one the extension never finished).
public nonisolated struct ShareHandoffManifest: Codable, Equatable, Sendable {
    /// Bumped when the format changes in a way an older app can't read.
    public static let currentVersion = 1
    public static let fileName = "manifest.json"

    public init(version: Int = Self.currentVersion, id: UUID, createdAt: Date, items: [ShareHandoffItem], recipient: ShareRecipient? = nil) {
        self.version = version
        self.id = id
        self.createdAt = createdAt
        self.items = items
        self.recipient = recipient
    }

    public var version: Int = Self.currentVersion
    public let id: UUID
    public let createdAt: Date
    public var items: [ShareHandoffItem]
    /// The device a shortcut sends to; nil lets the user choose in the app.
    public var recipient: ShareRecipient?
}

public nonisolated struct ShareRecipient: Codable, Equatable, Sendable {
    public let deviceID: UUID
    /// With its emoji, "🦊 Clever Fox".
    public let displayName: String

    public init(deviceID: UUID, displayName: String) {
        self.deviceID = deviceID
        self.displayName = displayName
    }
}

/// One shared item: a file copied into the handoff folder, or a piece of text.
public nonisolated struct ShareHandoffItem: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case image, video, file, text, url
    }

    public let kind: Kind
    /// For image, video and file: the copy's name inside the handoff folder.
    public var fileName: String?
    /// For text and url: the content.
    public var text: String?

    public init(kind: Kind, fileName: String? = nil, text: String? = nil) {
        self.kind = kind
        self.fileName = fileName
        self.text = text
    }

    public static func image(_ fileName: String) -> Self { .init(kind: .image, fileName: fileName) }
    public static func video(_ fileName: String) -> Self { .init(kind: .video, fileName: fileName) }
    public static func file(_ fileName: String) -> Self { .init(kind: .file, fileName: fileName) }
    public static func text(_ text: String) -> Self { .init(kind: .text, text: text) }
    public static func url(_ url: String) -> Self { .init(kind: .url, text: url) }

    var isAttachment: Bool { kind == .image || kind == .video || kind == .file }
}

/// Why a manifest can't be used.
public nonisolated enum ShareHandoffError: Error, Equatable {
    /// Not JSON, or not this format.
    case unreadable
    /// Written by a newer version of the app.
    case unsupportedVersion(Int)
    /// Nothing usable left after dropping invalid items.
    case empty
    /// The App Group container isn't available (missing entitlement).
    case containerUnavailable
}

nonisolated extension ShareHandoffManifest {
    /// Decodes and validates a manifest. Items that couldn't be sent safely
    /// (a file name that leaves the folder, empty text) are dropped; a manifest
    /// with none left is an error.
    public nonisolated static func decode(_ data: Data) throws(ShareHandoffError) -> ShareHandoffManifest {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let manifest: ShareHandoffManifest
        do {
            manifest = try decoder.decode(ShareHandoffManifest.self, from: data)
        } catch {
            throw .unreadable
        }
        guard manifest.version <= currentVersion else {
            throw .unsupportedVersion(manifest.version)
        }
        var valid = manifest
        valid.items = manifest.items.filter(\.isValid)
        guard !valid.items.isEmpty else { throw .empty }
        return valid
    }

    public nonisolated func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }
}

private extension ShareHandoffItem {
    nonisolated var isValid: Bool {
        if isAttachment {
            guard let fileName else { return false }
            return Self.isPlainFileName(fileName)
        }
        guard let text else { return false }
        return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// A single path component inside the handoff folder: no separators, no
    /// `..`, nothing hidden, not the manifest (in any case: the Mac's disk
    /// ignores case). Guards the app against reading outside the folder.
    nonisolated static func isPlainFileName(_ name: String) -> Bool {
        !name.isEmpty && !name.contains("/") && !name.contains("\\")
            && !name.hasPrefix(".") && name.lowercased() != ShareHandoffManifest.fileName
    }
}
