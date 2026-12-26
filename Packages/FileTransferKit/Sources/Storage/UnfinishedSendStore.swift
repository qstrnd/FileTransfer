import CryptoKit
import Domain
import Foundation
import OSLog

/// `UnfinishedSendGate` in the app's own folder: one folder per batch with a
/// `state.json`, its files, and the pieces being uploaded.
@MainActor
public final class UnfinishedSendStore: UnfinishedSendGate {
    nonisolated private static let log = Logger(subsystem: "com.qstrnd.FileTransfer", category: "UnfinishedSends")

    private let folder: URL

    public init(folder: URL = .applicationSupportDirectory.appending(path: "Outgoing", directoryHint: .isDirectory)) {
        self.folder = folder
        var place = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? place.setResourceValues(values)
    }

    public func all() -> [UnfinishedSend] {
        let places = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return places.compactMap { place in
            guard let data = try? Data(contentsOf: place.appending(path: "state.json")),
                  let send = try? JSONDecoder().decode(UnfinishedSend.self, from: data),
                  !send.isExpired(now: .now) else {
                try? FileManager.default.removeItem(at: place)
                return nil
            }
            return send.withIDFromKey
        }
    }

    public func save(_ send: UnfinishedSend) {
        do {
            try FileManager.default.createDirectory(at: place(send.id), withIntermediateDirectories: true)
            // Holds an upload token, so not readable before the first unlock.
            // Uploads end while the device is locked, so not stricter.
            try JSONEncoder().encode(send).write(
                to: place(send.id).appending(path: "state.json"),
                options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            Self.log.error("couldn't note progress: \(error.localizedDescription, privacy: .public)")
        }
    }

    public func remove(_ id: String) { try? FileManager.default.removeItem(at: place(id)) }

    public func url(of item: UnfinishedSend.Item, in id: String) -> URL { place(id).appending(path: item.file) }

    @concurrent
    public func keep(_ file: URL, as name: String, for id: String) async throws -> URL {
        let place = await place(id)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        let url = place.appending(path: name)
        // Shares its storage with the original, so it takes no time or room.
        try FileManager.default.copyItem(at: file, to: url)
        return url
    }

    @concurrent
    public func cut(_ range: Range<Int64>, of file: URL, for id: String) async throws -> (url: URL, sha256Hex: String) {
        let url = await place(id).appending(path: "\(file.lastPathComponent)@\(range.lowerBound)")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let source = try FileHandle(forReadingFrom: file)
        defer { try? source.close() }
        try source.seek(toOffset: UInt64(range.lowerBound))
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        let target = try FileHandle(forWritingTo: url)
        defer { try? target.close() }
        var hasher = SHA256()
        var left = range.count
        while left > 0 {
            guard let data = try source.read(upToCount: min(left, 1 << 20)), !data.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
            hasher.update(data: data)
            try target.write(contentsOf: data)
            left -= data.count
        }
        return (url, hasher.finalize().map { String(format: "%02x", $0) }.joined())
    }

    private func place(_ id: String) -> URL { folder.appending(path: id, directoryHint: .isDirectory) }
}
