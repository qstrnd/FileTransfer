import Foundation

/// One row of the web page, the same thing a history row shows in the app.
public nonisolated struct BrowserPageEntry: Identifiable, Sendable {
    public enum Kind: String, Encodable, Sendable { case text, photos, files }

    public struct File: Sendable {
        public let url: URL
        public let name: String
        public let size: Int64

        public init(url: URL, name: String, size: Int64) {
            self.url = url
            self.name = name
            self.size = size
        }

        public var isVideo: Bool { ["mp4", "mov", "m4v", "avi", "mkv", "webm"].contains((name as NSString).pathExtension.lowercased()) }
    }

    public let id: UUID
    public let date: Date
    /// Seen from the reader: for a visitor's own rows, what it received.
    public let isReceived: Bool
    public let emoji: String
    public let kind: Kind
    public let text: String?
    public let files: [File]

    public init(id: UUID, date: Date, isReceived: Bool, emoji: String, kind: Kind, text: String?, files: [File]) {
        self.id = id
        self.date = date
        self.isReceived = isReceived
        self.emoji = emoji
        self.kind = kind
        self.text = text
        self.files = files
    }
}

nonisolated extension BrowserPageEntry {
    /// How many rows a page loads; older ones stay in the app.
    public static let limit = 200

    /// What one visitor may see, newest first.
    ///
    /// - Parameters:
    ///   - own: rows exchanged with this visitor.
    ///   - history: this device's history, used only for `.allHistory`.
    ///   - names: every name this visitor has had since `joined`. Its transfers
    ///     are in the history too and would otherwise show twice.
    public static func page(
        own: [BrowserPageEntry], history: [TransferRecord], scope: BrowserPageScope,
        names: Set<String>, joined: Date, size: (URL) -> Int64?
    ) -> [BrowserPageEntry] {
        var entries = own
        if scope == .allHistory {
            entries += history.prefix(limit)
                .filter { record in record.date < joined || !record.peers.contains { names.contains($0.displayName) } }
                .compactMap { BrowserPageEntry(record: $0, size: size) }
        }
        return Array(entries.sorted { $0.date > $1.date }.prefix(limit))
    }

    /// Nil for a record with nothing left to show, e.g. its files are gone.
    public init?(record: TransferRecord, size: (URL) -> Int64?) {
        let files = record.attachmentURLs.compactMap { url in
            size(url).map { File(url: url, name: url.lastPathComponent, size: $0) }
        }
        let kind: Kind
        switch record.type {
        case .text, .contact: kind = .text
        case .photo: kind = .photos
        case .file, .document: kind = .files
        }
        if kind == .text ? (record.detail ?? "").isEmpty : files.isEmpty { return nil }
        self.init(
            id: record.id, date: record.date, isReceived: record.direction == .received,
            emoji: record.peerEmoji, kind: kind, text: kind == .text ? record.detail : nil, files: files
        )
    }
}
