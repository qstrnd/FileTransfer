import Foundation
import UniformTypeIdentifiers

/// Copies what another app shared, or a shortcut sends (photos, videos, files,
/// links, text), into a new App Group handoff folder and writes its manifest.
///
/// Framework adapter: reads `NSItemProvider`s, writes through the store. What
/// gets sent how is decided later, in the app (`ShareSendPlan`).
public struct SharedItemImporter {
    let store: AppGroupShareHandoffStore

    public init(store: AppGroupShareHandoffStore) { self.store = store }

    /// Returns the new handoff's id. Throws `.empty` if nothing could be read.
    public func importItems(from providers: [NSItemProvider], for recipient: ShareRecipient? = nil) async throws -> UUID {
        let id = UUID()
        let folder = try store.makeFolder(id: id)
        var names = UniqueNames()
        var items: [ShareHandoffItem] = []
        for provider in providers {
            if let item = await Self.load(provider, into: folder, names: &names) {
                items.append(item)
            }
        }
        guard !items.isEmpty else {
            store.remove(id)
            throw ShareHandoffError.empty
        }
        try store.commit(ShareHandoffManifest(id: id, createdAt: .now, items: items, recipient: recipient))
        return id
    }

    // MARK: - Loading one provider

    private static func load(
        _ provider: NSItemProvider, into folder: URL, names: inout UniqueNames
    ) async -> ShareHandoffItem? {
        if let type = provider.firstType(conformingTo: .movie),
           let name = await copyFile(provider, type: type, into: folder, names: &names) {
            return .video(name)
        }
        if let type = provider.firstType(conformingTo: .image) {
            if let name = await copyFile(provider, type: type, into: folder, names: &names) {
                return .image(name)
            }
            // Some apps offer only in-memory image data.
            if let name = await writeData(provider, type: type, into: folder, names: &names) {
                return .image(name)
            }
        }
        // A document with real content (PDF, ZIP, …), before links and text.
        // URLs and every text type are data too, so they're left out here:
        // text selected in Notes or Mail comes with RTF and HTML copies, and
        // should arrive as a message, not as "Item.rtf".
        if let type = provider.firstType(conformingTo: .data, excluding: [.url, .text]),
           let name = await copyFile(provider, type: type, into: folder, names: &names) {
            return .file(name)
        }
        // A folder, or a document that is one underneath.
        if let type = provider.firstType(conformingTo: .directory),
           let name = await copyFile(provider, type: type, into: folder, names: &names) {
            return .file(name)
        }
        // A named text document (a .txt or .html from Files) stays a file.
        if provider.isNamedDocument, let type = provider.firstType(conformingTo: .text),
           let name = await copyFile(provider, type: type, into: folder, names: &names) {
            return .file(name)
        }
        // A web link (Safari), or a bare file URL some apps share.
        if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
           let url = await loadObject(URL.self, from: provider) {
            if !url.isFileURL { return .url(url.absoluteString) }
            if let name = copyLocalFile(url, into: folder, names: &names) { return .file(name) }
        }
        if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
           let text = await loadObject(String.self, from: provider) {
            return .text(text)
        }
        // Rich text with no plain-text copy, or other data: keep it as a file.
        if let type = provider.firstType(conformingTo: .data, excluding: [.url]),
           let name = await copyFile(provider, type: type, into: folder, names: &names) {
            return .file(name)
        }
        return nil
    }

    /// Copies the provider's file for `type`. The system deletes its file when
    /// the callback returns, so the copy happens inside it.
    private static func copyFile(
        _ provider: NSItemProvider, type: UTType, into folder: URL, names: inout UniqueNames
    ) async -> String? {
        let suggested = provider.suggestedName
        let staged: (URL, String)? = await withCheckedContinuation { continuation in
            _ = provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, _ in
                guard let url else { return continuation.resume(returning: nil) }
                let staging = folder.appendingPathComponent(".staging-\(UUID().uuidString)")
                do {
                    try FileManager.default.copyItem(at: url, to: staging)
                    continuation.resume(returning: (staging, url.lastPathComponent))
                } catch {
                    continuation.resume(returning: nil)
                }
            }
        }
        guard let (staging, originalName) = staged else { return nil }
        let name = names.claim(fileName(suggested: suggested, original: originalName, type: type))
        do {
            try FileManager.default.moveItem(at: staging, to: folder.appendingPathComponent(name))
            return name
        } catch {
            try? FileManager.default.removeItem(at: staging)
            return nil
        }
    }

    private static func copyLocalFile(_ url: URL, into folder: URL, names: inout UniqueNames) -> String? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let original = sanitized(url.lastPathComponent) else { return nil }
        let name = names.claim(original)
        do {
            try FileManager.default.copyItem(at: url, to: folder.appendingPathComponent(name))
            return name
        } catch {
            return nil
        }
    }

    private static func writeData(
        _ provider: NSItemProvider, type: UTType, into folder: URL, names: inout UniqueNames
    ) async -> String? {
        let data: Data? = await withCheckedContinuation { continuation in
            _ = provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, _ in
                continuation.resume(returning: data)
            }
        }
        guard let data else { return nil }
        let name = names.claim(fileName(suggested: provider.suggestedName, original: nil, type: type))
        do {
            try data.write(to: folder.appendingPathComponent(name))
            return name
        } catch {
            return nil
        }
    }

    private static func loadObject<T: _ObjectiveCBridgeable & Sendable>(
        _ type: T.Type, from provider: NSItemProvider
    ) async -> T? where T._ObjectiveCType: NSItemProviderReading {
        await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: type) { object, _ in
                continuation.resume(returning: object)
            }
        }
    }

    // MARK: - Names

    /// The sharing app's name for the item, with an extension for its type;
    /// else the system's temporary file name; else a generic one.
    private static func fileName(suggested: String?, original: String?, type: UTType) -> String {
        let ext = original.map { ($0 as NSString).pathExtension }.flatMap { $0.isEmpty ? nil : $0 }
            ?? type.preferredFilenameExtension
        if let suggested = sanitized(suggested) {
            let hasExtension = !(suggested as NSString).pathExtension.isEmpty
            if hasExtension || ext == nil { return suggested }
            return "\(suggested).\(ext!)"
        }
        if let original = sanitized(original) { return original }
        return ext.map { "Item.\($0)" } ?? "Item"
    }

    private static func sanitized(_ name: String?) -> String? {
        guard var name = name?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        name = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: "\\", with: "-")
        while name.hasPrefix(".") { name.removeFirst() }
        name = String(name.prefix(120))
        // Case-insensitive: on the Mac's disk "Manifest.json" is manifest.json.
        guard !name.isEmpty, name.lowercased() != ShareHandoffManifest.fileName else { return nil }
        return name
    }
}

/// Adds " 2", " 3", … before the extension when a name is taken.
private struct UniqueNames {
    private var taken: Set<String> = []

    mutating func claim(_ name: String) -> String {
        var candidate = name
        var counter = 2
        while taken.contains(candidate.lowercased()) {
            let base = (name as NSString).deletingPathExtension
            let ext = (name as NSString).pathExtension
            candidate = ext.isEmpty ? "\(base) \(counter)" : "\(base) \(counter).\(ext)"
            counter += 1
        }
        taken.insert(candidate.lowercased())
        return candidate
    }
}

extension NSItemProvider {
    /// A provider for a file that keeps its name: by itself, one made from a
    /// file calls it "PDF document".
    public convenience init?(file: URL, named name: String? = nil) {
        self.init(contentsOf: file)
        suggestedName = name ?? file.lastPathComponent
    }
}

private extension NSItemProvider {
    /// The sharing app named the item with an extension, as Files does for
    /// documents; selected text has no such name.
    var isNamedDocument: Bool {
        guard let name = suggestedName else { return false }
        return !(name as NSString).pathExtension.isEmpty
    }

    func firstType(conformingTo parent: UTType, excluding excluded: [UTType] = []) -> UTType? {
        registeredTypeIdentifiers.lazy
            .compactMap { UTType($0) }
            .first { type in type.conforms(to: parent) && !excluded.contains { type.conforms(to: $0) } }
    }
}
