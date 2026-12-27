import CoreUtilities
import Foundation
import Testing

@Suite struct StoredZipTests {
    private let place: URL

    init() throws {
        place = FileManager.default.temporaryDirectory.appending(path: "zip-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
    }

    /// A folder with files, a folder in it, an empty one, hidden files and a link.
    private func makeFolder() throws -> URL {
        let folder = place.appending(path: "Trip 🏝")
        for path in ["Días/Tag 1", "Empty"] {
            try FileManager.default.createDirectory(at: folder.appending(path: path), withIntermediateDirectories: true)
        }
        try Data("one".utf8).write(to: folder.appending(path: "a.txt"))
        try Data(repeating: 7, count: 2_500_000).write(to: folder.appending(path: "Días/Tag 1/b.bin"))
        try Data().write(to: folder.appending(path: "Días/nothing"))
        try Data("x".utf8).write(to: folder.appending(path: ".hidden"))
        try Data("x".utf8).write(to: folder.appending(path: ".DS_Store"))
        try Data("secret".utf8).write(to: place.appending(path: "outside.txt"))
        try FileManager.default.createSymbolicLink(at: folder.appending(path: "link"), withDestinationURL: place.appending(path: "outside.txt"))
        return folder
    }

    private func pack(_ files: [(name: String, url: URL)]) throws -> URL {
        let archive = place.appending(path: "\(UUID().uuidString).zip")
        let zip = try StoredZip(files: files)
        try zip.write(to: archive)
        #expect(archive.sizeOnDisk == zip.size)
        return archive
    }

    private func unpack(_ archive: URL) throws -> URL {
        let target = place.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        try StoredZipReader.unpack(archive, into: target)
        return target
    }

    private func names(in folder: URL) throws -> Set<String> {
        Set(try FileManager.default.subpathsOfDirectory(atPath: folder.path(percentEncoded: false)).map(\.precomposedStringWithCanonicalMapping))
    }

    @Test func folderComesOutAsItWentIn() throws {
        let folder = try makeFolder()
        let date = Date(timeIntervalSince1970: 1_600_000_000)
        for path in ["a.txt", "Empty", "Días"] {
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: folder.appending(path: path).path(percentEncoded: false))
        }

        let copy = try unpack(pack([("Trip 🏝", folder)])).appending(path: "Trip 🏝")

        #expect(try names(in: copy) == ["a.txt", "Días", "Días/Tag 1", "Días/Tag 1/b.bin", "Días/nothing", "Empty", ".hidden"])
        #expect(try Data(contentsOf: copy.appending(path: "Días/Tag 1/b.bin")) == Data(repeating: 7, count: 2_500_000))
        #expect(copy.appending(path: "Empty").isFolder)
        for path in ["a.txt", "Empty", "Días"] {
            let attributes = try FileManager.default.attributesOfItem(atPath: copy.appending(path: path).path(percentEncoded: false))
            #expect(attributes[.modificationDate] as? Date == date)
        }
    }

    @Test func sameNamesAreKeptApart() throws {
        let folder = try makeFolder()
        let copy = try unpack(pack([("Trip", folder), ("trip", folder)]))
        #expect(try FileManager.default.contentsOfDirectory(atPath: copy.path(percentEncoded: false)).count == 2)
    }

    /// More than the old format can count.
    @Test func manyFiles() throws {
        let file = place.appending(path: "f")
        try Data().write(to: file)
        let copy = try unpack(pack((0..<66_000).map { (String($0), file) }))
        #expect(try FileManager.default.contentsOfDirectory(atPath: copy.path(percentEncoded: false)).count == 66_000)
    }

    @Test(arguments: ["../../aa", "/aaaaaaa", "a/../../", "a//aaaaa", "./aaaaaa", "a/./aaaa", "aaaaaa\0a"])
    func namesThatLeaveTheFolder(name: String) throws {
        let file = place.appending(path: "f")
        try Data("bad".utf8).write(to: file)
        var data = try Data(contentsOf: pack([("12345678", file)]))
        while let range = data.range(of: Data("12345678".utf8)) { data.replaceSubrange(range, with: Data(name.utf8)) }
        let archive = place.appending(path: "bad.zip")
        try data.write(to: archive)
        #expect(throws: (any Error).self) { try unpack(archive) }
        #expect(!FileManager.default.fileExists(atPath: place.deletingLastPathComponent().appending(path: "aa").path(percentEncoded: false)))
    }

    @Test func twoFilesOfOneName() throws {
        let file = place.appending(path: "f")
        try Data("bad".utf8).write(to: file)
        var data = try Data(contentsOf: pack([("name1", file), ("name2", file)]))
        while let range = data.range(of: Data("name2".utf8)) { data.replaceSubrange(range, with: Data("name1".utf8)) }
        let archive = place.appending(path: "bad.zip")
        try data.write(to: archive)
        #expect(throws: (any Error).self) { try unpack(archive) }
    }

    /// Whatever is broken, it fails or gives something, but doesn't crash or
    /// write more than came in.
    @Test func brokenArchives() throws {
        let folder = place.appending(path: "S")
        try FileManager.default.createDirectory(at: folder.appending(path: "T"), withIntermediateDirectories: true)
        try Data("content".utf8).write(to: folder.appending(path: "T/c"))
        let good = try Data(contentsOf: pack([("S", folder)]))
        let archive = place.appending(path: "broken.zip")
        for position in good.indices {
            for value in [UInt8(0), 0xFF, good[position] ^ 0x80] {
                var data = good
                data[position] = value
                try data.write(to: archive)
                let target = place.appending(path: "target")
                try? FileManager.default.removeItem(at: target)
                try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
                try? StoredZipReader.unpack(archive, into: target)
                #expect(target.sizeOnDisk ?? 0 <= Int64(good.count))
            }
            try good.prefix(position).write(to: archive)
            #expect(throws: (any Error).self) { try unpack(archive) }
        }
    }

    /// Other programs have to read it too: older versions of the app hand over
    /// the archive as it is.
    #if os(macOS)
    @Test func systemUnpacksIt() throws {
        let archive = try pack([("Trip 🏝", makeFolder())])
        let target = place.appending(path: "ditto")
        let ditto = try Process.run(URL(filePath: "/usr/bin/ditto"), arguments: ["-x", "-k", archive.path(percentEncoded: false), target.path(percentEncoded: false)])
        ditto.waitUntilExit()
        #expect(ditto.terminationStatus == 0)
        #expect(try names(in: target).contains("Trip 🏝/Días/Tag 1/b.bin"))
    }
    #endif

    @Test func packingStopsWhenCancelled() async throws {
        let folder = try makeFolder()
        let packing = Task { withUnsafeCurrentTask { $0?.cancel() }; _ = try StoredZip(files: [("Trip", folder)]) }
        await #expect(throws: CancellationError.self) { try await packing.value }
    }
}
