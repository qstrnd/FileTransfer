import Domain
import Foundation
import SwiftData

/// Persistent backing store for a single file/text transfer event.
/// Enums are stored as raw strings to avoid Swift 6 actor-isolation issues
/// that arise when RawRepresentable enum conformances interact with SwiftData.
@Model
public final class TransferItem {
    public var id: UUID
    public var peerEmoji: String
    public var peerName: String
    public var date: Date
    var directionRaw: String   // "sent" | "received"
    var typeRaw: String        // "text" | "photo" | "document" | "contact" | "file"
    public var detail: String?
    /// JSON-encoded array of paths relative to Application Support for cached attachments.
    var attachmentURLsJSON: String?
    /// Combined byte count of all attachments; nil for non-file transfers.
    public var fileBytes: Int64?
    /// JSON-encoded array of ContactInfo for contact transfers; nil for all other types.
    var contactsJSON: String?
    /// JSON-encoded array of every recipient/sender in this transfer (supports group shares).
    /// Nil for records persisted before multi-peer support — asRecord falls back to
    /// peerEmoji/peerName (the single-peer behavior those older rows were saved with).
    var peersJSON: String?

    public init(from record: TransferRecord) {
        self.id        = record.id
        self.peerEmoji = record.peerEmoji
        self.peerName  = record.peerName
        self.date      = record.date
        switch record.direction {
        case .sent:     self.directionRaw = "sent"
        case .received: self.directionRaw = "received"
        }
        switch record.type {
        case .text:     self.typeRaw = "text"
        case .photo:    self.typeRaw = "photo"
        case .document: self.typeRaw = "document"
        case .contact:  self.typeRaw = "contact"
        case .file:     self.typeRaw = "file"
        }
        self.detail = record.detail
        self.fileBytes = record.fileBytes

        // Store paths relative to Application Support so they survive container UUID changes.
        let appSupportBase = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let basePath = appSupportBase.path(percentEncoded: false)
        let relativePaths: [String] = record.attachmentURLs.map { url in
            let filePath = url.path(percentEncoded: false)
            guard filePath.hasPrefix(basePath) else { return url.absoluteString }
            var rel = String(filePath.dropFirst(basePath.count))
            if rel.hasPrefix("/") { rel = String(rel.dropFirst()) }
            return rel
        }
        if !relativePaths.isEmpty,
           let data = try? JSONEncoder().encode(relativePaths),
           let json = String(data: data, encoding: .utf8) {
            self.attachmentURLsJSON = json
        }

        if !record.contacts.isEmpty,
           let data = try? JSONEncoder().encode(record.contacts),
           let json = String(data: data, encoding: .utf8) {
            self.contactsJSON = json
        }

        if let data = try? JSONEncoder().encode(record.peers),
           let json = String(data: data, encoding: .utf8) {
            self.peersJSON = json
        }
    }

    @MainActor var asRecord: TransferRecord {
        let direction: TransferDirection = directionRaw == "sent" ? .sent : .received
        let type: TransferType = switch typeRaw {
            case "photo":    .photo
            case "document": .document
            case "contact":  .contact
            case "file":     .file
            default:         .text
        }

        var attachmentURLs: [URL] = []
        if let json = attachmentURLsJSON,
           let data = json.data(using: .utf8),
           let strings = try? JSONDecoder().decode([String].self, from: data) {
            let appSupportBase = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            attachmentURLs = strings.compactMap { string -> URL? in
                if string.hasPrefix("file://") {
                    // Legacy absolute URL — re-anchor by extracting the
                    // TransferAttachments/… suffix and resolving against the live base.
                    guard let legacyURL = URL(string: string) else { return nil }
                    let legacyPath = legacyURL.path(percentEncoded: false)
                    if let range = legacyPath.range(of: "/TransferAttachments/") {
                        let suffix = String(legacyPath[range.lowerBound...].dropFirst())
                        return appSupportBase.appending(path: suffix, directoryHint: .notDirectory)
                    }
                    return legacyURL
                } else {
                    // Relative path — resolve against current Application Support.
                    return appSupportBase.appending(path: string, directoryHint: .notDirectory)
                }
            }
        }

        var contacts: [ContactInfo] = []
        if let json = contactsJSON,
           let data = json.data(using: .utf8),
           let decoded = try? JSONDecoder().decode([ContactInfo].self, from: data) {
            contacts = decoded
        }

        var peers: [Peer] = []
        if let json = peersJSON,
           let data = json.data(using: .utf8),
           let decoded = try? JSONDecoder().decode([Peer].self, from: data),
           !decoded.isEmpty {
            peers = decoded
        } else {
            peers = [Peer(displayName: "\(peerEmoji) \(peerName)")]
        }

        return TransferRecord(
            id: id, peers: peers,
            date: date, direction: direction, type: type, detail: detail,
            attachmentURLs: attachmentURLs, fileBytes: fileBytes,
            contacts: contacts
        )
    }
}
