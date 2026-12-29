import CoreUtilities
import Foundation

/// Encodes/decodes the custom `X-FT-*` headers that carry transfer-item
/// metadata over the HTTP data plane. Pure and symmetric: whatever `encode`
/// produces, `decode` reconstructs (and vice versa), which the unit tests
/// verify both ways.
///
/// Filenames are hex-encoded UTF-8 because HTTP header
/// values can't safely carry arbitrary Unicode.
public nonisolated enum TransferHTTPHeaders {
    public nonisolated static let transferID    = "X-FT-Transfer-ID"
    public nonisolated static let payload       = "X-FT-Payload"
    public nonisolated static let index         = "X-FT-Index"
    public nonisolated static let total         = "X-FT-Total"
    public nonisolated static let kind          = "X-FT-Kind"
    public nonisolated static let ext           = "X-FT-Ext"
    /// The file is the archive of a folder. Earlier versions don't know it and
    /// keep the archive, so its name says that it's one.
    public nonisolated static let folder        = "X-FT-Folder"
    nonisolated static let nameHex       = "X-FT-Name-Hex"
    nonisolated static let sha256        = "X-FT-SHA256"
    public nonisolated static let senderID      = "X-FT-Sender-ID"
    /// Upload token issued by the receiver over the connection (see `UploadAuthorizing`).
    public nonisolated static let auth          = "X-FT-Auth"
    /// Instead of the token when the upload isn't encrypted (see `UploadProof`).
    public nonisolated static let proof         = "X-FT-Proof"
    /// Set by a sender that can go on where an upload broke off. The receiver
    /// refuses the whole file from such a sender when it has some of it (416).
    public nonisolated static let resumes       = "X-FT-Resumes"
    /// The piece the body is, see `FilePart`. Without it, it's the whole file.
    public nonisolated static let part          = "X-FT-Part"
    public nonisolated static let partSHA256    = "X-FT-Part-SHA256"
    /// Size of the whole file, when asking what's missing.
    public nonisolated static let size          = "X-FT-Size"
    /// The answer: the ranges the receiver doesn't have, see `ByteRangeSet.text`.
    public nonisolated static let missing       = "X-FT-Missing"
    /// Upper bound on items per transfer; anything larger is not a real batch.
    nonisolated static let maxItemsPerTransfer = 10_000

    /// The `X-FT-Auth` value, looked up case-insensitively.
    public nonisolated static func authToken(in rawHeaders: [String: String]) -> String? {
        rawHeaders.first { $0.key.caseInsensitiveCompare(auth) == .orderedSame }?.value
    }

    /// The `X-FT-Proof` value, looked up case-insensitively.
    public nonisolated static func proof(in rawHeaders: [String: String]) -> String? {
        rawHeaders.first { $0.key.caseInsensitiveCompare(proof) == .orderedSame }?.value
    }

    /// Who uploads. The name isn't in the headers: it's the one the device has
    /// on its connection, so what's shown there and here is always the same.
    public struct Sender: Sendable, Equatable {
        public let deviceID: UUID
        public let displayName: String

        public init(deviceID: UUID, displayName: String) {
            self.deviceID = deviceID
            self.displayName = displayName
        }
    }

    // MARK: - Encode

    public nonisolated static func encode(
        item: IncomingTransferItemInfo, senderID: UUID, sha256Hex: String?
    ) -> [String: String] {
        var headers: [String: String] = [
            transferID:    item.transferID,
            payload:       item.payload.rawValue,
            index:         String(item.index),
            total:         String(item.total),
            ext:           item.fileExtension,
            Self.senderID: senderID.uuidString,
        ]
        headers[sha256] = sha256Hex
        if item.kind != .regular { headers[kind] = item.kind.rawValue }
        if item.isFolder == true { headers[folder] = "1" }
        if let name = item.fileName { headers[nameHex] = HexCoding.encode(name) }
        return headers
    }

    // MARK: - Decode

    /// Returns nil when any required header is missing or malformed. The
    /// checksum may be missing, see `PeerAbility.lateChecksum`.
    /// Header lookup is case-insensitive per RFC 9110.
    public nonisolated static func decode(
        _ rawHeaders: [String: String]
    ) -> (item: IncomingTransferItemInfo, senderID: UUID, sha256Hex: String?)? {
        let headers = Dictionary(
            rawHeaders.map { ($0.key.lowercased(), $0.value) },
            uniquingKeysWith: { first, _ in first }
        )
        func value(_ name: String) -> String? { headers[name.lowercased()] }

        guard
            let id = value(transferID), SafeFileName.isSafeIdentifier(id),
            let payloadRaw = value(payload),
            let payloadKind = IncomingTransferItemInfo.Payload(rawValue: payloadRaw),
            let idx = value(index).flatMap(Int.init), idx >= 0,
            let ttl = value(total).flatMap(Int.init), ttl > 0, ttl <= maxItemsPerTransfer, idx < ttl,
            let fileExt = value(ext), !fileExt.isEmpty,
            value(sha256).map({ $0.count == 64 }) ?? true,
            let sender = value(senderID).flatMap(UUID.init(uuidString:))
        else { return nil }

        let mediaKind = value(kind).flatMap(MediaFileKind.init(rawValue:)) ?? .regular
        // Peer-controlled: reduced to a single safe path component.
        let name = value(nameHex).flatMap(HexCoding.decode).flatMap(SafeFileName.sanitize)
        // Files must carry their original name; media names are optional.
        if payloadKind == .file && name == nil { return nil }

        let item = IncomingTransferItemInfo(
            transferID: id, index: idx, total: ttl,
            payload: payloadKind, kind: mediaKind,
            fileName: name, fileExtension: SafeFileName.sanitizeExtension(fileExt),
            isFolder: payloadKind == .file && value(folder) == "1"
        )
        return (item, sender, value(sha256)?.lowercased())
    }
}
