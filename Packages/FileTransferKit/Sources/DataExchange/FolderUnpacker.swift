import CoreUtilities
import Foundation
import OSLog

/// Turns the archive of a folder back into the folder.
nonisolated enum FolderUnpacker {
    private static let log = Logger(subsystem: "com.qstrnd.FileTransfer", category: "Folders")

    /// The folder in place of the archive. Nil when it can't be unpacked: then
    /// the archive is still there, and as good as nothing better.
    @concurrent
    static func unpack(_ archive: URL, named name: String, room: StorageRoom = .shared) async -> URL? {
        let place = FileManager.default.temporaryDirectory.appending(path: "\(LeftoverFiles.fromDevice)\(UUID().uuidString)")
        do {
            // Together the files aren't larger than the archive.
            guard let size = archive.sizeOnDisk, let claim = room.claim(size) else { throw CocoaError(.fileWriteOutOfSpace) }
            defer { withExtendedLifetime(claim) {} }
            // Not a name the folder could have.
            let content = place.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: content, withIntermediateDirectories: true)
            try StoredZipReader.unpack(archive, into: content)
            let items = try FileManager.default.contentsOfDirectory(atPath: content.path(percentEncoded: false))
            guard items.count == 1, let only = items.first.map({ content.appending(path: $0) }), only.isDirectory else {
                throw StoredZipReader.Unreadable()
            }
            let folder = place.appending(path: name)
            try FileManager.default.moveItem(at: only, to: folder)
            try? FileManager.default.removeItem(at: content)
            try? FileManager.default.removeItem(at: archive)
            return folder
        } catch {
            log.error("couldn't unpack a folder: \(error.localizedDescription, privacy: .public)")
            try? FileManager.default.removeItem(at: place)
            return nil
        }
    }
}
