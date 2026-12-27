import Foundation
import zlib

/// A ZIP archive of files as they are, without compressing them: photos and
/// videos don't shrink. Built as a list of parts, so an archive of any size is
/// streamed from the original files and its length is known in advance.
public nonisolated struct StoredZip: Sendable {
    public enum Part: Sendable {
        case data(Data)
        case file(URL, size: Int64)
    }

    public private(set) var parts: [Part] = []
    public private(set) var size: Int64 = 0

    private static let limit32 = UInt64(UInt32.max)

    /// A folder comes with everything in it, under its name.
    ///
    /// Reads every file once for its checksum, so not for the main actor.
    /// Stops when the task is cancelled.
    public init(files: [(name: String, url: URL)]) throws {
        var entries: [Entry] = []
        var usedNames: Set<String> = []
        for file in files {
            try Self.add(file.url, named: Self.unique(file.name, in: &usedNames), to: &entries)
        }

        var directory = Data()
        for entry in entries {
            let name = Data(entry.name.utf8)
            // The format has two bytes for it.
            guard name.count <= Int(UInt16.max) else { throw CocoaError(.fileWriteInvalidFileName) }
            let (crc, length) = try entry.isFolder ? (0, 0) : Self.checksum(of: entry.url)
            let offset = UInt64(size)
            let isLarge = length >= Self.limit32
            var dateField = Data()
            if let date = entry.modified, let seconds = Int32(exactly: date.timeIntervalSince1970.rounded(.down)) {
                dateField.append16(0x5455); dateField.append16(5); dateField.append(1); dateField.append32(UInt32(bitPattern: seconds))
            }

            // Sizes past 4 GB go in a ZIP64 extra field.
            var localExtra = Data()
            if isLarge { localExtra.append16(1); localExtra.append16(16); localExtra.append64(length); localExtra.append64(length) }
            localExtra.append(dateField)
            var header = Data()
            header.append32(ZipFormat.entry)
            header.append16(isLarge ? 45 : 20)
            header.appendCommon(crc: crc, length: length, isLarge: isLarge, nameLength: name.count, extraLength: localExtra.count)
            header.append(name)
            header.append(localExtra)
            append(.data(header), Int64(header.count))
            if !entry.isFolder { append(.file(entry.url, size: Int64(length)), Int64(length)) }

            let isFar = offset >= Self.limit32
            var fields = Data()
            if isLarge { fields.append64(length); fields.append64(length) }
            if isFar { fields.append64(offset) }
            var extra = Data()
            if !fields.isEmpty { extra.append16(1); extra.append16(UInt16(fields.count)); extra.append(fields) }
            extra.append(dateField)
            directory.append32(ZipFormat.directoryEntry)
            directory.append16(45)
            directory.append16(isLarge || isFar ? 45 : 20)
            directory.appendCommon(crc: crc, length: length, isLarge: isLarge, nameLength: name.count, extraLength: extra.count)
            directory.append16(0) // comment
            directory.append16(0) // disk
            directory.append16(0) // internal attributes
            directory.append32(entry.isFolder ? 0x10 : 0) // external attributes
            directory.append32(isFar ? .max : UInt32(offset))
            directory.append(name)
            directory.append(extra)
        }

        let start = UInt64(size), length = UInt64(directory.count), count = entries.count
        var end = directory
        if start >= Self.limit32 || length >= Self.limit32 || count >= 0xFFFF {
            end.append32(ZipFormat.end64)
            end.append64(44)
            end.append16(45); end.append16(45)
            end.append32(0); end.append32(0)
            end.append64(UInt64(count)); end.append64(UInt64(count))
            end.append64(length); end.append64(start)
            end.append32(ZipFormat.end64Locator)
            end.append32(0); end.append64(start + length); end.append32(1)
        }
        end.append32(ZipFormat.end)
        end.append16(0); end.append16(0)
        end.append16(UInt16(min(count, 0xFFFF))); end.append16(UInt16(min(count, 0xFFFF)))
        end.append32(UInt32(min(length, Self.limit32))); end.append32(UInt32(min(start, Self.limit32)))
        end.append16(0)
        append(.data(end), Int64(end.count))
    }

    private struct Entry {
        /// Ends with a slash for a folder.
        let name: String
        let url: URL
        let isFolder: Bool
        let modified: Date?
    }

    /// Links are left out: what they point to may be outside the folder. So is
    /// the Finder's note of how a folder looks.
    private static func add(_ url: URL, named name: String, to entries: inout [Entry]) throws {
        try Task.checkCancellation()
        let path = url.path(percentEncoded: false)
        let attributes = try FileManager.default.attributesOfItem(atPath: path)
        let modified = attributes[.modificationDate] as? Date
        switch attributes[.type] as? FileAttributeType {
        case .typeDirectory:
            entries.append(Entry(name: name + "/", url: url, isFolder: true, modified: modified))
            for child in try FileManager.default.contentsOfDirectory(atPath: path).sorted() where child != ".DS_Store" {
                try add(url.appending(path: child), named: "\(name)/\(child)", to: &entries)
            }
        case .typeRegular:
            entries.append(Entry(name: name, url: url, isFolder: false, modified: modified))
        default:
            break
        }
    }

    /// Writes the archive to a new file. Stops when the task is cancelled, and
    /// fails when a file changed its size in the meantime.
    public func write(to url: URL) throws {
        try Data().write(to: url, options: .withoutOverwriting)
        let output = try FileHandle(forWritingTo: url)
        defer { try? output.close() }
        for part in parts {
            switch part {
            case .data(let data):
                try output.write(contentsOf: data)
            case .file(let source, let size):
                let input = try FileHandle(forReadingFrom: source)
                defer { try? input.close() }
                var left = size
                while left > 0 {
                    try autoreleasepool {
                        try Task.checkCancellation()
                        guard let chunk = try input.read(upToCount: Int(min(left, 1 << 20))), !chunk.isEmpty else {
                            throw CocoaError(.fileReadCorruptFile)
                        }
                        try output.write(contentsOf: chunk)
                        left -= Int64(chunk.count)
                    }
                }
            }
        }
    }

    private mutating func append(_ part: Part, _ length: Int64) {
        parts.append(part)
        size += length
    }

    private static func checksum(of url: URL) throws -> (crc: UInt32, length: UInt64) {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var crc = crc32(0, nil, 0)
        var length: UInt64 = 0
        while try autoreleasepool(invoking: {
            try Task.checkCancellation()
            guard let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty else { return false }
            chunk.withUnsafeBytes { crc = crc32(crc, $0.bindMemory(to: Bytef.self).baseAddress, uInt(chunk.count)) }
            length += UInt64(chunk.count)
            return true
        }) {}
        return (UInt32(crc), length)
    }

    /// "IMG_1.jpg" twice becomes "IMG_1.jpg" and "IMG_1 2.jpg".
    private static func unique(_ name: String, in used: inout Set<String>) -> String {
        var candidate = name, number = 2
        while !used.insert(candidate.lowercased()).inserted {
            let ext = (name as NSString).pathExtension, stem = (name as NSString).deletingPathExtension
            candidate = ext.isEmpty ? "\(stem) \(number)" : "\(stem) \(number).\(ext)"
            number += 1
        }
        return candidate
    }
}

nonisolated enum ZipFormat {
    static let entry: UInt32 = 0x0403_4b50
    static let directoryEntry: UInt32 = 0x0201_4b50
    static let end: UInt32 = 0x0605_4b50
    static let end64: UInt32 = 0x0606_4b50
    static let end64Locator: UInt32 = 0x0706_4b50
}

private nonisolated extension Data {
    mutating func append16(_ value: UInt16) { Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) } }
    mutating func append32(_ value: UInt32) { Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) } }
    mutating func append64(_ value: UInt64) { Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) } }

    /// The fields the local header and the directory share.
    mutating func appendCommon(crc: UInt32, length: UInt64, isLarge: Bool, nameLength: Int, extraLength: Int) {
        append16(0x0800) // names are UTF-8
        append16(0)      // stored
        append16(0)      // time
        append16(0x0021) // 1 January 1980
        append32(crc)
        append32(isLarge ? .max : UInt32(length))
        append32(isLarge ? .max : UInt32(length))
        append16(UInt16(nameLength))
        append16(UInt16(extraLength))
    }
}
