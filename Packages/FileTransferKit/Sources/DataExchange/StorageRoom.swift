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

    init(available: @escaping @Sendable () -> Int64? = {
        try? FileManager.default.temporaryDirectory
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
    }) {
        self.available = available
    }

    /// Given back when it's released.
    final class Claim: @unchecked Sendable {
        private let room: StorageRoom
        private var left: Int64
        fileprivate init(_ room: StorageRoom, _ bytes: Int64) { (self.room, left) = (room, bytes) }

        /// These bytes are written now, so the system counts them.
        func wrote(_ bytes: Int64) {
            room.lock.withLock {
                let part = min(bytes, left)
                left -= part
                room.claimed -= part
            }
        }

        deinit { room.lock.withLock { room.claimed -= left } }
    }

    /// Nil when there isn't enough.
    /// - Parameter whole: what the rest of the file needs, when `bytes` are only a piece of it.
    func claim(_ bytes: Int64, whole: Int64? = nil) -> Claim? {
        guard bytes >= 0 else { return nil }
        let available = available()
        return lock.withLock {
            // The system couldn't tell. Writing fails if it's really full.
            if let available, max(bytes, whole ?? 0) > available - Self.reserve - claimed { return nil }
            // More than any device holds; adding it up must not overflow.
            guard bytes < Int64.max / 2 - claimed else { return nil }
            claimed += bytes
            return Claim(self, bytes)
        }
    }
}
