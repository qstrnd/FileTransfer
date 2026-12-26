@testable import Domain
@testable import FileTransfer
import Foundation
@testable import ShareHandoff
import Testing
import UIKit
@testable import TransferFeature

/// The App Group store and the use case over it, on a temporary folder: what
/// the app offers, and that the App Group copy is gone after send or discard.
@MainActor
struct ShareHandoffUseCaseTests {
    private let base: URL
    private let inboxRoot: URL
    private let claimRoot: URL
    private let store: AppGroupShareHandoffStore
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    init() throws {
        base = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShareHandoffTests-\(UUID().uuidString)", isDirectory: true)
        inboxRoot = base.appendingPathComponent("inbox", isDirectory: true)
        claimRoot = base.appendingPathComponent("claimed", isDirectory: true)
        store = AppGroupShareHandoffStore(root: inboxRoot, claimRoot: claimRoot)
    }

    /// Writes a share the way the extension does: files first, manifest last.
    @discardableResult
    private func share(_ files: [String: String], texts: [String] = [], age: TimeInterval = 5, for recipient: ShareRecipient? = nil) throws -> UUID {
        let id = UUID()
        let folder = try store.makeFolder(id: id)
        var items: [ShareHandoffItem] = []
        for (name, contents) in files.sorted(by: { $0.key < $1.key }) {
            try Data(contents.utf8).write(to: folder.appendingPathComponent(name))
            items.append(name.hasSuffix(".jpg") ? .image(name) : .file(name))
        }
        items += texts.map(ShareHandoffItem.text)
        try store.commit(ShareHandoffManifest(id: id, createdAt: now.addingTimeInterval(-age), items: items, recipient: recipient))
        return id
    }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }
    private func inboxFolder(_ id: UUID) -> URL { inboxRoot.appendingPathComponent(id.uuidString) }

    // MARK: - A shortcut's device

    private let fox = ShareRecipient(deviceID: UUID(), displayName: "🦊 Fox")

    @Test func aShortcutsDevice_isWaitedFor_untilSentOrRefused() throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let useCase = ShareHandoffUseCase(inbox: store)
        try share(["a.jpg": "A"], for: fox)
        useCase.refresh(now: now)
        #expect(useCase.recipient == fox)
        useCase.stopWaiting()
        useCase.refresh(now: now)
        #expect(useCase.recipient == nil && useCase.pending != nil)

        try share(["b.jpg": "B"], age: 1, for: fox)
        useCase.refresh(now: now)
        #expect(useCase.recipient == fox)
        #expect(useCase.claim() != nil && useCase.recipient == nil)
    }

    @Test func aShortcutsDevice_isNotWaitedForLater() throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let useCase = ShareHandoffUseCase(inbox: store)
        try share(["a.jpg": "A"], age: ShareHandoffUseCase.recipientWait + 1, for: fox)
        useCase.refresh(now: now)
        #expect(useCase.pending != nil && useCase.recipient == nil)
    }

    @Test func theImporterKeepsNamesAndKinds() async throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let folder = base.appendingPathComponent("source", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let pdf = folder.appendingPathComponent("Trip.pdf")
        try Data("%PDF".utf8).write(to: pdf)
        let id = try await SharedItemImporter(store: store).importItems(
            from: [try #require(NSItemProvider(file: pdf)), NSItemProvider(object: "Hello" as NSString)], for: fox)
        let manifest = try #require(store.entries().first { $0.id == id }?.manifest)
        #expect(manifest.items.map(\.kind) == [.file, .text])
        #expect(manifest.items.map(\.fileName) == ["Trip.pdf", nil])
        #expect(manifest.items.last?.text == "Hello" && manifest.recipient == fox)
    }

    @Test func theClipboard_isReadLikeAShare() async throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let board = UIPasteboard.withUniqueName()
        defer { UIPasteboard.remove(withName: board.name) }
        let importer = SharedItemImporter(store: store)
        func items() async throws -> [ShareHandoffItem.Kind] {
            let id = try await importer.importItems(from: board.itemProviders)
            return try #require(store.entries().first { $0.id == id }?.manifest).items.map(\.kind)
        }
        board.string = "Hello"
        #expect(try await items() == [.text])
        board.url = URL(string: "https://example.com")
        #expect(try await items() == [.url])
        board.image = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { $0.fill(CGRect(x: 0, y: 0, width: 4, height: 4)) }
        #expect(try await items() == [.image])
        board.items = []
        await #expect(throws: ShareHandoffError.empty) { try await items() }
    }

    // MARK: - Store

    @Test func storeListsCommittedAndInProgressShares() throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let done = try share(["a.pdf": "A"])
        let writing = UUID()
        _ = try store.makeFolder(id: writing)

        let entries = Dictionary(uniqueKeysWithValues: store.entries().map { ($0.id, $0) })
        #expect(entries[done]?.manifest?.items == [.file("a.pdf")])
        #expect(entries[writing] != nil)
        #expect(entries[writing]?.manifest == nil)
    }

    @Test func storeIgnoresAManifestForAnotherFolder() throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let id = UUID()
        let folder = try store.makeFolder(id: id)
        let foreign = ShareHandoffManifest(id: UUID(), createdAt: now, items: [.text("x")])
        try foreign.encoded().write(to: folder.appendingPathComponent(ShareHandoffManifest.fileName))
        #expect(store.entries().first?.manifest == nil)
    }

    @Test func emptyOrMissingInboxHasNoEntries() {
        #expect(store.entries().isEmpty)
    }

    // MARK: - Use case

    @Test func offersTheNewestShare() throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let older = try share(["old.pdf": "1"], age: 60)
        let newest = try share(["IMG.jpg": "2"], texts: ["caption"], age: 5)
        let useCase = ShareHandoffUseCase(inbox: store)

        useCase.refresh(now: now)

        let plan = try #require(useCase.pending)
        #expect(plan.id == newest)
        #expect(plan.text == "caption")
        #expect(plan.attachments == .media([.init(url: inboxFolder(newest).appendingPathComponent("IMG.jpg"))]))
        // Replaced by the newer share.
        #expect(!exists(inboxFolder(older)))
    }

    @Test func claimMovesFilesOutOfTheAppGroup() throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let id = try share(["Report.pdf": "pdf bytes"])
        let useCase = ShareHandoffUseCase(inbox: store)
        useCase.refresh(now: now)

        let plan = try #require(useCase.claim())

        #expect(useCase.pending == nil)
        #expect(!exists(inboxFolder(id)))
        guard case .files(let files) = plan.attachments else {
            Issue.record("expected files, got \(plan.attachments)")
            return
        }
        let url = try #require(files.first?.url)
        #expect(url.path.hasPrefix(claimRoot.path))
        // Still readable after the App Group copy is gone, for the send and Retry.
        #expect(try String(contentsOf: url, encoding: .utf8) == "pdf bytes")
        // Nothing to offer once claimed.
        useCase.refresh(now: now)
        #expect(useCase.pending == nil)
    }

    @Test func discardDeletesTheCopies() throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let id = try share(["a.pdf": "A"])
        let useCase = ShareHandoffUseCase(inbox: store)
        useCase.refresh(now: now)

        useCase.discard()

        #expect(useCase.pending == nil)
        #expect(!exists(inboxFolder(id)))
    }

    @Test func refreshDropsExpiredShares() throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let id = try share(["a.pdf": "A"], age: ShareHandoffInbox.maxAge + 60)
        let useCase = ShareHandoffUseCase(inbox: store)

        useCase.refresh(now: now)

        #expect(useCase.pending == nil)
        #expect(!exists(inboxFolder(id)))
    }

    @Test func claimWhenFilesVanishedReturnsNil() throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let id = try share(["a.pdf": "A"])
        let useCase = ShareHandoffUseCase(inbox: store)
        useCase.refresh(now: now)
        try FileManager.default.removeItem(at: inboxFolder(id))

        #expect(useCase.claim() == nil)
        #expect(useCase.pending == nil)
    }

    @Test func claimedCopiesAreDeletedLaterUnlessASendIsShowing() throws {
        defer { try? FileManager.default.removeItem(at: base) }
        try share(["clip.mov": "video"])
        let useCase = ShareHandoffUseCase(inbox: store)
        useCase.refresh(now: now)
        let plan = try #require(useCase.claim())
        let claimedFolder = try #require(plan.attachmentFolder)
        // Claim dates the folder by the real clock; judge relative to it.
        let claimedAt = try #require(
            try claimedFolder.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        )
        let later = claimedAt.addingTimeInterval(ShareHandoffInbox.claimedGrace + 60)

        useCase.refresh(now: claimedAt.addingTimeInterval(60))
        #expect(exists(claimedFolder), "kept right after Send, for the history copy")

        useCase.refresh(now: later, sendOnScreen: true)
        #expect(exists(claimedFolder), "kept while the send or its Retry is showing")

        useCase.refresh(now: later)
        #expect(!exists(claimedFolder))
    }

    @Test func withoutAnAppGroupNothingIsOffered() {
        let useCase = ShareHandoffUseCase(inbox: nil)
        useCase.refresh(now: now)
        #expect(useCase.pending == nil)
        #expect(useCase.claim() == nil)
    }
}

private extension ShareSendPlan {
    /// The folder the attachments were claimed into.
    var attachmentFolder: URL? {
        switch attachments {
        case .none: nil
        case .media(let files), .files(let files): files.first?.url.deletingLastPathComponent()
        }
    }
}
