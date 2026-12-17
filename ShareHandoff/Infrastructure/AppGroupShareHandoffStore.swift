import Foundation

/// The App Group inbox: `<container>/ShareHandoffs/<UUID>/`, each folder
/// holding copied files and `manifest.json`.
///
/// The extension writes through `makeFolder` and `commit`; the app reads and
/// cleans up through `ShareHandoffInboxGate`. Takes its root in `init` so
/// tests can point it at a temporary folder.
final class AppGroupShareHandoffStore: ShareHandoffInboxGate {
    private let root: URL
    /// Where `claim` moves files: app-private, outside the App Group.
    private let claimRoot: URL
    private let fileManager = FileManager.default

    init(root: URL, claimRoot: URL) {
        self.root = root
        self.claimRoot = claimRoot
    }

    /// The store in the shared App Group container, or nil when the target
    /// lacks the App Group entitlement.
    convenience init?(appGroup: String = ShareHandoffLink.appGroupIdentifier) {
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
    func makeFolder(id: UUID) throws -> URL {
        let folder = root.appendingPathComponent(id.uuidString, isDirectory: true)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Writes the manifest, which marks the share complete.
    func commit(_ manifest: ShareHandoffManifest) throws {
        let folder = root.appendingPathComponent(manifest.id.uuidString, isDirectory: true)
        try manifest.encoded().write(
            to: folder.appendingPathComponent(ShareHandoffManifest.fileName), options: .atomic
        )
    }

    // MARK: - ShareHandoffInboxGate (app)

    func entries() -> [ShareHandoffEntry] {
        let folders = (try? fileManager.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        return folders.compactMap { folder in
            guard let id = UUID(uuidString: folder.lastPathComponent) else { return nil }
            let manifestURL = folder.appendingPathComponent(ShareHandoffManifest.fileName)
            let manifest = (try? Data(contentsOf: manifestURL))
                .flatMap { try? ShareHandoffManifest.decode($0) }
                // A manifest naming another folder's id isn't this folder's.
                .flatMap { $0.id == id ? $0 : nil }
            let modified = (try? folder.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate ?? .distantPast
            return ShareHandoffEntry(id: id, manifest: manifest, modifiedAt: modified)
        }
    }

    func folderURL(for id: UUID) -> URL? {
        let folder = root.appendingPathComponent(id.uuidString, isDirectory: true)
        return fileManager.fileExists(atPath: folder.path) ? folder : nil
    }

    func claim(_ id: UUID) throws -> URL {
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
        return destination
    }

    func remove(_ id: UUID) {
        try? fileManager.removeItem(at: root.appendingPathComponent(id.uuidString, isDirectory: true))
    }
}
