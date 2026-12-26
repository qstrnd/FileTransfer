import Foundation

/// The App Group inbox: `<container>/ShareHandoffs/<UUID>/`, each folder
/// holding copied files and `manifest.json`.
///
/// The extension writes through `makeFolder` and `commit`; the app reads and
/// cleans up through `ShareHandoffInboxGate`. Takes its root in `init` so
/// tests can point it at a temporary folder.
public final class AppGroupShareHandoffStore: ShareHandoffInboxGate {
    private let root: URL
    /// Where `claim` moves files: app-private, outside the App Group.
    private let claimRoot: URL
    private let fileManager = FileManager.default

    public init(root: URL, claimRoot: URL) {
        self.root = root
        self.claimRoot = claimRoot
    }

    /// The store in the shared App Group container, or nil when the target
    /// lacks the App Group entitlement.
    public convenience init?(appGroup: String = ShareHandoffLink.appGroupIdentifier) {
        guard let container = FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroup) else { return nil }
        self.init(
            root: container.appendingPathComponent("ShareHandoffs", isDirectory: true),
            claimRoot: FileManager.default.temporaryDirectory
                .appendingPathComponent("SharedFromApps", isDirectory: true)
        )
    }

    // MARK: - Writing (extension)

    /// Creates an empty folder for a new share.
    public func makeFolder(id: UUID) throws -> URL {
        let folder = root.appendingPathComponent(id.uuidString, isDirectory: true)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Writes the manifest, which marks the share complete.
    public func commit(_ manifest: ShareHandoffManifest) throws {
        let folder = root.appendingPathComponent(manifest.id.uuidString, isDirectory: true)
        try manifest.encoded().write(
            to: folder.appendingPathComponent(ShareHandoffManifest.fileName), options: .atomic
        )
    }

    // MARK: - ShareHandoffInboxGate (app)

    public func entries() -> [ShareHandoffEntry] {
        folders(in: root).compactMap { folder in
            guard let id = UUID(uuidString: folder.lastPathComponent) else { return nil }
            let manifestURL = folder.appendingPathComponent(ShareHandoffManifest.fileName)
            let manifest = (try? Data(contentsOf: manifestURL))
                .flatMap { try? ShareHandoffManifest.decode($0) }
                // A manifest naming another folder's id isn't this folder's.
                .flatMap { $0.id == id ? $0 : nil }
            return ShareHandoffEntry(id: id, manifest: manifest, modifiedAt: modificationDate(of: folder))
        }
    }

    public func claimedEntries() -> [ShareHandoffEntry] {
        folders(in: claimRoot).compactMap { folder in
            UUID(uuidString: folder.lastPathComponent).map {
                ShareHandoffEntry(id: $0, manifest: nil, modifiedAt: modificationDate(of: folder))
            }
        }
    }

    public func removeClaimed(_ id: UUID) {
        try? fileManager.removeItem(at: claimRoot.appendingPathComponent(id.uuidString, isDirectory: true))
    }

    private func folders(in directory: URL) -> [URL] {
        (try? fileManager.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        )) ?? []
    }

    private func modificationDate(of folder: URL) -> Date {
        (try? folder.resourceValues(forKeys: [.contentModificationDateKey]))?
            .contentModificationDate ?? .distantPast
    }

    public func folderURL(for id: UUID) -> URL? {
        let folder = root.appendingPathComponent(id.uuidString, isDirectory: true)
        return fileManager.fileExists(atPath: folder.path) ? folder : nil
    }

    public func claim(_ id: UUID) throws -> URL {
        let source = root.appendingPathComponent(id.uuidString, isDirectory: true)
        let destination = claimRoot.appendingPathComponent(id.uuidString, isDirectory: true)
        try fileManager.createDirectory(at: claimRoot, withIntermediateDirectories: true)
        try? fileManager.removeItem(at: destination)
        do {
            try fileManager.moveItem(at: source, to: destination)
        } catch {
            // Different volumes (shouldn't happen on iOS): copy, then delete.
            try fileManager.copyItem(at: source, to: destination)
            try? fileManager.removeItem(at: source)
        }
        // Dated by the claim, not by the extension's write, for cleanup.
        try? fileManager.setAttributes([.modificationDate: Date()], ofItemAtPath: destination.path)
        return destination
    }

    public func remove(_ id: UUID) {
        try? fileManager.removeItem(at: root.appendingPathComponent(id.uuidString, isDirectory: true))
    }
}
