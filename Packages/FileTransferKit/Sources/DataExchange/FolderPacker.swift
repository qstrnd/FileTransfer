import CoreUtilities
import Domain
import Foundation

/// Packs folders into archives to be sent. A folder that goes to several
/// devices at once is packed only once.
@MainActor
final class FolderPacker {
    private struct Job {
        let task: Task<URL, Error>
        var waiting: Set<UUID> = []
    }

    private var jobs: [URL: Job] = [:]
    private let room: StorageRoom

    init(room: StorageRoom = .shared) { self.room = room }

    /// An archive the caller deletes when it's done with it. Packing stops when
    /// everyone who waits for it was cancelled.
    func archive(of folder: URL, named name: String) async throws -> URL {
        let id = UUID()
        var job = jobs[folder] ?? Job(task: Task { [room] in try await Self.pack(folder, named: name, room: room) })
        job.waiting.insert(id)
        jobs[folder] = job
        defer { leave(folder, id) }
        return try await withTaskCancellationHandler {
            let shared = try await job.task.value
            try Task.checkCancellation()
            let own = Self.newPlace()
            // Shares its storage with the other copies.
            try FileManager.default.copyItem(at: shared, to: own)
            return own
        } onCancel: {
            Task { @MainActor [weak self] in self?.leave(folder, id) }
        }
    }

    /// The last one takes the archive away.
    private func leave(_ folder: URL, _ id: UUID) {
        guard let task = jobs[folder]?.task, jobs[folder]?.waiting.remove(id) != nil,
              jobs[folder]?.waiting.isEmpty == true else { return }
        jobs[folder] = nil
        task.cancel()
        Task { if let shared = try? await task.value { try? FileManager.default.removeItem(at: shared) } }
    }

    nonisolated private static func newPlace() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "\(LeftoverFiles.packed)\(UUID().uuidString).zip")
    }

    @concurrent
    nonisolated private static func pack(_ folder: URL, named name: String, room: StorageRoom) async throws -> URL {
        let place = newPlace()
        let zip = try StoredZip(files: [(name: name, url: folder)])
        guard let claim = room.claim(zip.size) else { throw TransferSendError.noRoomToPack }
        defer { withExtendedLifetime(claim) {} }
        do {
            try zip.write(to: place)
            return place
        } catch {
            try? FileManager.default.removeItem(at: place)
            throw (error as? CocoaError)?.code == .fileWriteOutOfSpace ? TransferSendError.noRoomToPack : error
        }
    }
}
