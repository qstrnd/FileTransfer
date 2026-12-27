import Foundation

/// Room on this device for what others send. Several files can arrive at once,
/// each small enough alone and too large together, so each claims what it needs.
public nonisolated final class StorageRoom: @unchecked Sendable {
    public static let shared = StorageRoom()
    /// Left free, so another device can't fill this one up.
    static let reserve: Int64 = 500 * 1024 * 1024

    private let available: @Sendable () -> Int64?
    private let lock = NSLock()
    private var claimed: Int64 = 0
    /// The part of it that belongs to pieces of one file.
    private var claimedByFile: [String: Int64] = [:]

    init(available: @escaping @Sendable () -> Int64? = {
        try? FileManager.default.temporaryDirectory
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
    }) {
        self.available = available
    }

    /// Given back when it's released.
    final class Claim: @unchecked Sendable {
        private let room: StorageRoom
        private let file: String?
        private var left: Int64
        fileprivate init(_ room: StorageRoom, _ bytes: Int64, _ file: String?) { (self.room, left, self.file) = (room, bytes, file) }

        /// These bytes are written now, so the system counts them.
        func wrote(_ bytes: Int64) {
            room.lock.withLock {
                let part = min(bytes, left)
                left -= part
                room.giveBack(part, of: file)
            }
        }

        deinit { room.lock.withLock { room.giveBack(left, of: file) } }
    }

    /// Call with the lock held.
    private func giveBack(_ bytes: Int64, of file: String?) {
        claimed -= bytes
        guard let file, let before = claimedByFile[file] else { return }
        claimedByFile[file] = before > bytes ? before - bytes : nil
    }

    /// Nil when there isn't enough.
    /// - Parameters:
    ///   - whole: what the rest of the file needs, when `bytes` are only a piece of it.
    ///   - file: which one that is. Its other pieces on their way are in `whole` already.
    func claim(_ bytes: Int64, whole: Int64? = nil, of file: String? = nil) -> Claim? {
        guard bytes >= 0 else { return nil }
        let available = available()
        return lock.withLock {
            // More than any device holds; adding it up must not overflow.
            guard bytes < Int64.max / 2 - claimed else { return nil }
            let own = file.flatMap { claimedByFile[$0] } ?? 0
            // The system couldn't tell? Writing fails if it's really full.
            if let available, max(own + bytes, whole ?? 0) > available - Self.reserve - (claimed - own) { return nil }
            claimed += bytes
            if let file { claimedByFile[file] = own + bytes }
            return Claim(self, bytes, file)
        }
    }
}
