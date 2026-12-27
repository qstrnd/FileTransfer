import Foundation
import zlib

/// Unpacks what `StoredZip` packs, and only that: files that aren't compressed,
/// one after the other.
///
/// The archive comes from another device, so nothing in it is taken for
/// granted. Every name has to stay inside the folder, no file can take the
/// place of another, and all of them together can't be larger than the archive.
public nonisolated enum StoredZipReader {
    public struct Unreadable: Error { public init() {} }

    struct Entry {
        let path: [String]
        let isFolder: Bool
        let crc: UInt32
        let length: Int64
        /// Of its header.
        let offset: Int64
        let modified: Date?
    }

    /// The directory of a million files is about 100 MB.
    private static let maxDirectoryLength: Int64 = 100 << 20
    private static let maxDepth = 100

    /// - Parameter folder: a new, empty one. When this fails, there may be
    ///   some files in it.
    public static func unpack(_ archive: URL, into folder: URL) throws {
        let input = try FileHandle(forReadingFrom: archive)
        defer { try? input.close() }
        let (entries, end) = try directory(of: input)
        var folders: [(URL, Date)] = []
        var made: Set<[String]> = [[]]
        func makeFolder(_ path: [String]) throws {
            guard made.insert(path).inserted else { return }
            try FileManager.default.createDirectory(
                at: path.reduce(folder) { $0.appending(path: $1) }, withIntermediateDirectories: true)
        }
        var position: Int64 = 0
        for entry in entries {
            try Task.checkCancellation()
            // In order and without overlaps, so together they fit the archive.
            guard entry.offset >= position, entry.offset <= end - 30 else { throw Unreadable() }
            let header = try read(30, at: entry.offset, from: input)
            guard header.number(at: 0, as: UInt32.self) == ZipFormat.entry else { throw Unreadable() }
            let start = entry.offset + 30 + Int64(header.number(at: 26, as: UInt16.self)) + Int64(header.number(at: 28, as: UInt16.self))
            guard start <= end, entry.length <= end - start else { throw Unreadable() }
            position = start + entry.length

            let target = entry.path.reduce(folder) { $0.appending(path: $1) }
            if entry.isFolder {
                try makeFolder(entry.path)
                if let date = entry.modified { folders.append((target, date)) }
            } else {
                try makeFolder(Array(entry.path.dropLast()))
                try copy(entry, from: input, at: start, to: target)
            }
        }
        // At last, since every new file changes the one of its folder.
        for (url, date) in folders.reversed() {
            try? FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path(percentEncoded: false))
        }
    }

    private static func copy(_ entry: Entry, from input: FileHandle, at start: Int64, to target: URL) throws {
        // Fails when there's a file already.
        let descriptor = open(target.path(percentEncoded: false), O_WRONLY | O_CREAT | O_EXCL, 0o644)
        guard descriptor >= 0 else { throw CocoaError(errno == ENOSPC ? .fileWriteOutOfSpace : .fileWriteUnknown) }
        let output = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? output.close() }
        if entry.length > 0 { try input.seek(toOffset: UInt64(start)) }
        var left = entry.length
        var crc = crc32(0, nil, 0)
        while left > 0 {
            try autoreleasepool {
                try Task.checkCancellation()
                guard let chunk = try input.read(upToCount: Int(min(left, 1 << 20))), !chunk.isEmpty else { throw Unreadable() }
                chunk.withUnsafeBytes { crc = crc32(crc, $0.bindMemory(to: Bytef.self).baseAddress, uInt(chunk.count)) }
                try output.write(contentsOf: chunk)
                left -= Int64(chunk.count)
            }
        }
        guard UInt32(crc) == entry.crc else { throw Unreadable() }
        guard let date = entry.modified else { return }
        let time = timeval(tv_sec: Int(date.timeIntervalSince1970), tv_usec: 0)
        _ = [time, time].withUnsafeBufferPointer { futimes(descriptor, $0.baseAddress) }
    }

    // MARK: - Directory

    /// Everything the archive says it holds, and where its files end.
    private static func directory(of input: FileHandle) throws -> (entries: [Entry], start: Int64) {
        let size = Int64(try input.seekToEnd())
        guard size >= 22 else { throw Unreadable() }
        let end = try read(22, at: size - 22, from: input)
        guard end.number(at: 0, as: UInt32.self) == ZipFormat.end else { throw Unreadable() }
        var count = UInt64(end.number(at: 10, as: UInt16.self))
        var length = UInt64(end.number(at: 12, as: UInt32.self))
        var start = UInt64(end.number(at: 16, as: UInt32.self))
        if size >= 42 {
            let locator = try read(20, at: size - 42, from: input)
            if locator.number(at: 0, as: UInt32.self) == ZipFormat.end64Locator {
                let place = try position(locator.number(at: 8, as: UInt64.self), within: size - 56)
                let end64 = try read(56, at: place, from: input)
                guard end64.number(at: 0, as: UInt32.self) == ZipFormat.end64 else { throw Unreadable() }
                count = end64.number(at: 32, as: UInt64.self)
                length = end64.number(at: 40, as: UInt64.self)
                start = end64.number(at: 48, as: UInt64.self)
            }
        }
        let from = try position(start, within: size)
        let bytes = try position(length, within: min(size - from, maxDirectoryLength))
        let data = try read(Int(bytes), at: from, from: input)

        var entries: [Entry] = []
        var at = 0
        while at < data.count {
            guard data.count - at >= 46, data.number(at: at, as: UInt32.self) == ZipFormat.directoryEntry else { throw Unreadable() }
            let nameLength = Int(data.number(at: at + 28, as: UInt16.self))
            let extraLength = Int(data.number(at: at + 30, as: UInt16.self))
            let next = at + 46 + nameLength + extraLength + Int(data.number(at: at + 32, as: UInt16.self))
            guard next <= data.count else { throw Unreadable() }
            entries.append(try entry(
                data.subdata(in: at..<at + 46),
                name: data.subdata(in: at + 46..<at + 46 + nameLength),
                extra: data.subdata(in: at + 46 + nameLength..<at + 46 + nameLength + extraLength), within: from))
            at = next
        }
        guard UInt64(entries.count) == count else { throw Unreadable() }
        return (entries, from)
    }

    private static func entry(_ header: Data, name: Data, extra: Data, within size: Int64) throws -> Entry {
        // Neither encrypted nor compressed.
        guard header.number(at: 8, as: UInt16.self) & 1 == 0, header.number(at: 10, as: UInt16.self) == 0,
              let name = String(data: name, encoding: .utf8) else { throw Unreadable() }
        let packed = header.number(at: 20, as: UInt32.self), unpacked = header.number(at: 24, as: UInt32.self)
        guard packed == unpacked else { throw Unreadable() }
        var length = UInt64(packed), offset = UInt64(header.number(at: 42, as: UInt32.self))
        var modified: Date?
        var at = 0
        while extra.count - at >= 4 {
            let id = extra.number(at: at, as: UInt16.self), fieldEnd = at + 4 + Int(extra.number(at: at + 2, as: UInt16.self))
            guard fieldEnd <= extra.count else { throw Unreadable() }
            var place = at + 4
            if id == 1 {
                func next() throws -> UInt64 {
                    guard fieldEnd - place >= 8 else { throw Unreadable() }
                    defer { place += 8 }
                    return extra.number(at: place, as: UInt64.self)
                }
                if packed == .max {
                    length = try next()
                    guard try next() == length else { throw Unreadable() }
                }
                if offset == UInt64(UInt32.max) { offset = try next() }
            } else if id == 0x5455, fieldEnd - place >= 5, extra.number(at: place, as: UInt8.self) & 1 == 1 {
                modified = Date(timeIntervalSince1970: Double(Int32(bitPattern: extra.number(at: place + 1, as: UInt32.self))))
            }
            at = fieldEnd
        }
        let isFolder = name.hasSuffix("/")
        guard !isFolder || length == 0 else { throw Unreadable() }
        return Entry(
            path: try path(isFolder ? String(name.dropLast()) : name), isFolder: isFolder,
            crc: header.number(at: 16, as: UInt32.self),
            length: try position(length, within: size), offset: try position(offset, within: size), modified: modified)
    }

    /// Only names of files and folders, no way out.
    private static func path(_ name: String) throws -> [String] {
        let parts = name.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count <= maxDepth, parts.allSatisfy({
            !$0.isEmpty && $0 != "." && $0 != ".." && !$0.unicodeScalars.contains("\0") && $0.utf8.count <= 255
        }) else { throw Unreadable() }
        return parts
    }

    private static func position(_ value: UInt64, within limit: Int64) throws -> Int64 {
        guard let value = Int64(exactly: value), value <= limit else { throw Unreadable() }
        return value
    }

    private static func read(_ count: Int, at offset: Int64, from input: FileHandle) throws -> Data {
        guard count > 0 else { return Data() }
        guard offset >= 0 else { throw Unreadable() }
        try input.seek(toOffset: UInt64(offset))
        guard let data = try input.read(upToCount: count), data.count == count else { throw Unreadable() }
        return data
    }
}

private nonisolated extension Data {
    /// Little-endian. The caller checks that it's there.
    func number<T: FixedWidthInteger>(at offset: Int, as type: T.Type) -> T {
        withUnsafeBytes { T(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: T.self)) }
    }
}
