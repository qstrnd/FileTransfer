import Foundation

enum TransferDirection: Sendable {
    case sent, received
}

enum TransferType: Sendable {
    case text, photo, document, contact, file

    var systemImage: String {
        switch self {
        case .text:     "text.bubble.fill"
        case .photo:    "photo"
        case .document: "doc.fill"
        case .contact:  "person.fill"
        case .file:     "doc.fill"
        }
    }
}

struct TransferRecord: Identifiable, Hashable, Sendable {
    let id: UUID
    /// At least one peer. For group transfers, all recipients are listed.
    let peers: [Peer]
    let date: Date
    let direction: TransferDirection
    let type: TransferType
    let detail: String?
    /// Persistent file:// URLs for cached attachment copies. Empty when not applicable.
    let attachmentURLs: [URL]
    /// Combined byte count of all attachments; nil for types with no files (e.g. text).
    let fileBytes: Int64?
    /// Non-empty only when type == .contact. Ordered list of contacts in this transfer.
    let contacts: [ContactInfo]

    nonisolated var peerEmoji: String { peers.first?.emojiComponent ?? "" }
    nonisolated var peerName: String { peers.first?.nameComponent ?? "" }

    init(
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
    init(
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

    static func == (lhs: TransferRecord, rhs: TransferRecord) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

