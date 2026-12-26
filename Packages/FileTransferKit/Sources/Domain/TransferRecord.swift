import Foundation

public nonisolated enum TransferDirection: Sendable {
    case sent, received
}

public nonisolated enum TransferType: Sendable {
    case text, photo, document, contact, file

    public var systemImage: String {
        switch self {
        case .text:     "text.bubble.fill"
        case .photo:    "photo"
        case .document: "doc.fill"
        case .contact:  "person.fill"
        case .file:     "doc.fill"
        }
    }
}

public nonisolated struct TransferRecord: Identifiable, Hashable, Sendable {
    public let id: UUID
    /// At least one peer. For group transfers, all recipients are listed.
    public let peers: [Peer]
    public let date: Date
    public let direction: TransferDirection
    public let type: TransferType
    public let detail: String?
    /// Persistent file:// URLs for cached attachment copies. Empty when not applicable.
    public let attachmentURLs: [URL]
    /// Combined byte count of all attachments; nil for types with no files (e.g. text).
    public let fileBytes: Int64?
    /// Non-empty only when type == .contact. Ordered list of contacts in this transfer.
    public let contacts: [ContactInfo]

    public nonisolated var peerEmoji: String { peers.first?.emojiComponent ?? "" }
    public nonisolated var peerName: String { peers.first?.nameComponent ?? "" }

    public init(
        id: UUID = UUID(),
        peers: [Peer],
        date: Date = .now,
        direction: TransferDirection,
        type: TransferType,
        detail: String? = nil,
        attachmentURLs: [URL] = [],
        fileBytes: Int64? = nil,
        contacts: [ContactInfo] = []
    ) {
        self.id = id
        self.peers = peers
        self.date = date
        self.direction = direction
        self.type = type
        self.detail = detail
        self.attachmentURLs = attachmentURLs
        self.fileBytes = fileBytes
        self.contacts = contacts
    }

    /// Convenience init for single-peer records — all existing call sites continue to compile.
    public init(
        id: UUID = UUID(),
        peerEmoji: String,
        peerName: String,
        date: Date = .now,
        direction: TransferDirection,
        type: TransferType,
        detail: String? = nil,
        attachmentURLs: [URL] = [],
        fileBytes: Int64? = nil,
        contacts: [ContactInfo] = []
    ) {
        self.init(
            id: id,
            peers: [Peer(displayName: "\(peerEmoji) \(peerName)")],
            date: date,
            direction: direction,
            type: type,
            detail: detail,
            attachmentURLs: attachmentURLs,
            fileBytes: fileBytes,
            contacts: contacts
        )
    }

    public static func == (lhs: TransferRecord, rhs: TransferRecord) -> Bool { lhs.id == rhs.id }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

