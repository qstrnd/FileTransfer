import Foundation

/// What two connected devices say to each other, one JSON object per message.
///
/// A message this version doesn't know is skipped, so a later version can add
/// one without breaking older apps. Renaming or changing one does break them.
nonisolated enum PeerMessage: Codable, Equatable, Sendable {
    /// Opens a connection: who is asking. `isReconnect` is set when the asking
    /// device was already accepted before.
    case hello(deviceID: UUID, name: String, isReconnect: Bool)
    case accepted(deviceID: UUID, name: String)
    case declined
    /// The asking device withdrew before it got an answer.
    case cancelled
    /// The sender is closing the connection.
    case bye

    case text(String)
    case contact(Data)
    case ping
    case pong
    /// The secret for uploading to the sender's file server.
    case uploadToken(String)
    /// The sender gave up on a batch.
    case abandoned(transferID: String)
    /// How much of an item has arrived so far, for the sender's progress bar.
    case received(itemKey: String, bytes: Int64)

    /// Starts a stream of its own, followed by the file's bytes.
    case file(PeerFileHeader)
    /// Answers `file` once every byte is stored.
    case fileStored

    /// Longest message accepted, so a peer can't make this device reserve memory.
    static let maxBytes = 16 << 20
    /// The same for a device nobody has accepted yet.
    static let maxBytesBeforeAccepting = 4 << 10
    /// Longest device name shown.
    static let maxNameLength = 80

    /// The message behind its length (4 bytes, big-endian). Nil when too long.
    func framed() -> Data? {
        guard let body = try? JSONEncoder().encode(self), body.count <= Self.maxBytes else { return nil }
        return withUnsafeBytes(of: UInt32(body.count).bigEndian) { Data($0) } + body
    }

    static func length(fromPrefix prefix: Data) -> Int {
        prefix.reduce(0) { $0 << 8 | Int($1) }
    }

    /// Nil for a message of a later version, or nonsense.
    init?(body: Data) {
        guard let message = try? JSONDecoder().decode(Self.self, from: body) else { return nil }
        self = message
    }

    /// A peer controls its name: no control characters, no wall of text.
    static func cleanName(_ raw: String) -> String {
        let visible = String(String.UnicodeScalarView(raw.unicodeScalars.filter {
            // Joiners are what emoji such as families are built with.
            $0 == "\u{200D}" || !CharacterSet.controlCharacters.contains($0)
        }))
        return String(visible.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxNameLength))
    }
}

/// Describes a file sent over the connection itself.
nonisolated struct PeerFileHeader: Codable, Equatable, Sendable {
    let transferID: String
    let index: Int
    let total: Int
    /// `IncomingTransferItemInfo.Payload`
    let payload: String
    /// `MediaFileKind`
    let kind: String
    let name: String?
    let fileExtension: String
    let bytes: Int64

    init(_ item: IncomingTransferItemInfo, bytes: Int64) {
        transferID = item.transferID
        index = item.index
        total = item.total
        payload = item.payload.rawValue
        kind = item.kind.rawValue
        name = item.fileName
        fileExtension = item.fileExtension
        self.bytes = bytes
    }

    /// The item with everything the peer chose checked or cleaned. Nil when it
    /// makes no sense.
    var item: IncomingTransferItemInfo? {
        guard SafeFileName.isSafeIdentifier(transferID),
              total > 0, total <= TransferHTTPHeaders.maxItemsPerTransfer, (0..<total).contains(index),
              bytes >= 0,
              let payload = IncomingTransferItemInfo.Payload(rawValue: payload),
              let kind = MediaFileKind(rawValue: kind) else { return nil }
        let safeName = name.flatMap(SafeFileName.sanitize)
        guard payload == .media || safeName != nil else { return nil }
        return IncomingTransferItemInfo(
            transferID: transferID, index: index, total: total, payload: payload, kind: kind,
            fileName: safeName, fileExtension: SafeFileName.sanitizeExtension(fileExtension)
        )
    }
}
