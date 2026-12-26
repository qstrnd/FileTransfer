import Foundation

/// A file that arrives over one or more connections. When a connection breaks,
/// what arrived stays, and the next one continues from there.
///
/// Only the latest attempt can write: a connection the network has forgotten
/// about may still deliver its last bytes after its successor began.
public nonisolated final class ResumableFile: @unchecked Sendable {
    public struct Superseded: Error {}
    public struct Gap: Error {}

    public let url: URL
    private let lock = NSLock()
    private var handle: FileHandle?
    private var attempt = 0
    private var length: Int64 = 0

    public init(url: URL) { self.url = url }

    public var received: Int64 { lock.withLock { length } }

    /// Continues at `offset`, which can't be past what has arrived. Returns
    /// this attempt's number, for `write` and `end`.
    public func begin(at offset: Int64) throws -> Int {
        try lock.withLock {
            guard (0...length).contains(offset) else { throw Gap() }
            attempt += 1
            try? handle?.close()
            handle = nil
            let path = url.path(percentEncoded: false)
            if !FileManager.default.fileExists(atPath: path) {
                guard offset == 0 else { throw Gap() }
                FileManager.default.createFile(atPath: path, contents: nil)
            }
            let new = try FileHandle(forWritingTo: url)
            try new.truncate(atOffset: UInt64(offset))
            handle = new
            length = offset
            return attempt
        }
    }

    public func write(_ data: Data, attempt: Int) throws {
        try lock.withLock {
            guard attempt == self.attempt, let handle else { throw Superseded() }
            try handle.write(contentsOf: data)
            length += Int64(data.count)
        }
    }

    public func end(attempt: Int) {
        lock.withLock {
            guard attempt == self.attempt else { return }
            try? handle?.close()
            handle = nil
        }
    }

    public func remove() {
        lock.withLock {
            attempt += 1
            try? handle?.close()
            handle = nil
            length = 0
            try? FileManager.default.removeItem(at: url)
        }
    }
}
