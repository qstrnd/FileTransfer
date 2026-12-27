import CoreUtilities
@testable import Domain
@testable import FileTransfer
import Foundation
@testable import Storage
import Testing
@testable import TransferFeature

@MainActor
struct FolderContentsTests {
    private func makeFolder() throws -> URL {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString).appending(path: "Trip")
        try FileManager.default.createDirectory(at: folder.appending(path: "Day 2"), withIntermediateDirectories: true)
        for name in ["10.txt", "9.txt", ".hidden", "Day 2/a.txt", "Day 2/.b"] {
            try Data("12345".utf8).write(to: folder.appending(path: name))
        }
        return folder
    }

    @Test func listsWhatAPersonWouldSee() async throws {
        let folder = try makeFolder()
        let items = await FolderContentsService().contents(of: folder)
        #expect(items.map(\.name) == ["9.txt", "10.txt", "Day 2"])
        #expect(items.map(\.content) == [.file(bytes: 5), .file(bytes: 5), .folder(itemCount: 1)])
        #expect(await FolderContentsService().contents(of: folder.appending(path: "nowhere")).isEmpty)
    }

    @Test func historyKeepsTheWholeFolder() async throws {
        let folder = try makeFolder()
        let cache = TransferAttachmentCache(), id = UUID()
        defer { cache.delete(recordID: id) }
        let kept = try #require(await cache.cache([folder], names: ["Trip"], forRecord: id).first)
        #expect(kept.lastPathComponent == "Trip" && kept.isFolder)
        #expect(await cache.fileBytes(for: [kept]) == 25)
    }

    @Test func aFolderHasItsOwnLook() throws {
        let folder = try makeFolder()
        #expect(DocumentCardView.symbolName(forExtension: folder.fileType) == "folder.fill")
        #expect(folder.appending(path: "9.txt").fileType == "TXT")
    }
}
