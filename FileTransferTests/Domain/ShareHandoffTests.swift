@testable import Domain
@testable import FileTransfer
import Foundation
@testable import ShareHandoff
import Testing
@testable import TransferFeature

/// Pure logic of the share-extension handoff: the manifest format, how items
/// are sent, which share is offered, and the share link. No clock: every
/// time-dependent check passes `now` explicitly.
struct ShareHandoffManifestTests {
    private let id = UUID()
    private let created = Date(timeIntervalSince1970: 1_800_000_000)

    private func json(_ object: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: object)
    }

    @Test func roundTripsThroughJSON() throws {
        let manifest = ShareHandoffManifest(id: id, createdAt: created, items: [
            .image("IMG_1.heic"), .video("Clip.mov"), .file("Report.pdf"),
            .text("hello"), .url("https://example.com"),
        ])
        #expect(try ShareHandoffManifest.decode(manifest.encoded()) == manifest)
    }

    @Test func rejectsGarbage() {
        #expect(throws: ShareHandoffError.unreadable) {
            try ShareHandoffManifest.decode(Data("not json".utf8))
        }
    }

    @Test func rejectsNewerVersion() throws {
        let data = try json([
            "version": ShareHandoffManifest.currentVersion + 1,
            "id": id.uuidString, "createdAt": "2027-01-15T08:00:00Z",
            "items": [["kind": "text", "text": "hi"]],
        ])
        #expect(throws: ShareHandoffError.unsupportedVersion(ShareHandoffManifest.currentVersion + 1)) {
            try ShareHandoffManifest.decode(data)
        }
    }

    @Test func dropsItemsThatCouldEscapeTheFolderOrAreEmpty() throws {
        let manifest = ShareHandoffManifest(id: id, createdAt: created, items: [
            .file("../../Library/secret"), .file("a/b.txt"), .file(".hidden"),
            .file(ShareHandoffManifest.fileName), .file("Manifest.JSON"), .image(""),
            ShareHandoffItem(kind: .file),            // no name
            .text("   \n"), ShareHandoffItem(kind: .url), // no text
            .file("Keep.pdf"), .text("Keep me"),
        ])
        let decoded = try ShareHandoffManifest.decode(manifest.encoded())
        #expect(decoded.items == [.file("Keep.pdf"), .text("Keep me")])
    }

    @Test func manifestWithNothingUsableIsEmpty() throws {
        let manifest = ShareHandoffManifest(id: id, createdAt: created, items: [.file("../x"), .text(" ")])
        #expect(throws: ShareHandoffError.empty) {
            try ShareHandoffManifest.decode(manifest.encoded())
        }
    }

    @Test func unknownKindIsUnreadable() throws {
        let data = try json([
            "version": 1, "id": id.uuidString, "createdAt": "2027-01-15T08:00:00Z",
            "items": [["kind": "hologram", "fileName": "x"]],
        ])
        #expect(throws: ShareHandoffError.unreadable) { try ShareHandoffManifest.decode(data) }
    }
}

struct ShareSendPlanTests {
    private let folder = URL(fileURLWithPath: "/tmp/handoff", isDirectory: true)

    private func plan(_ items: [ShareHandoffItem]) -> ShareSendPlan {
        ShareSendPlan(manifest: ShareHandoffManifest(id: UUID(), createdAt: .distantPast, items: items),
                      folder: folder)
    }

    @Test func photosAndVideosGoAsMedia() {
        let result = plan([.image("A.heic"), .video("B.mov")])
        #expect(result.attachments == .media([
            .init(url: folder.appendingPathComponent("A.heic")),
            .init(url: folder.appendingPathComponent("B.mov"), isVideo: true),
        ]))
        #expect(result.text == nil)
        #expect(result.attachmentCount == 2)
    }

    @Test func videosAreMarked() {
        let result = plan([.image("A.heic"), .video("B.mov")])
        guard case .media(let files) = result.attachments else {
            Issue.record("expected media")
            return
        }
        #expect(files.map(\.isVideo) == [false, true])
    }

    @Test func anyDocumentSendsEverythingAsFiles() {
        let result = plan([.image("A.heic"), .file("B.pdf")])
        #expect(result.attachments == .files([
            .init(url: folder.appendingPathComponent("A.heic")),
            .init(url: folder.appendingPathComponent("B.pdf")),
        ]))
    }

    @Test func textsAndLinksJoinIntoOneMessage() {
        let result = plan([.url("https://example.com"), .text("  Look at this  ")])
        #expect(result.text == "https://example.com\nLook at this")
        #expect(result.attachments == .none)
        #expect(result.attachmentCount == 0)
    }

    @Test func mediaKeepsItsBaseName() {
        let file = ShareSendPlan.SharedFile(url: folder.appendingPathComponent("IMG_0001.HEIC"))
        #expect(file.baseName == "IMG_0001")
    }
}

struct ShareHandoffInboxTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func entry(age: TimeInterval, complete: Bool = true) -> ShareHandoffEntry {
        let id = UUID()
        let date = now.addingTimeInterval(-age)
        return ShareHandoffEntry(
            id: id,
            manifest: complete ? ShareHandoffManifest(id: id, createdAt: date, items: [.text("x")]) : nil,
            modifiedAt: date
        )
    }

    @Test func offersTheNewestAndDropsOlderShares() {
        let old = entry(age: 600), newest = entry(age: 5), middle = entry(age: 60)
        let triage = ShareHandoffInbox.triage([old, newest, middle], now: now)
        #expect(triage.current?.id == newest.id)
        #expect(Set(triage.stale) == [old.id, middle.id])
    }

    @Test func expiredShareIsDropped() {
        let expired = entry(age: ShareHandoffInbox.maxAge + 1)
        let triage = ShareHandoffInbox.triage([expired], now: now)
        #expect(triage.current == nil)
        #expect(triage.stale == [expired.id])
    }

    @Test func shareStillBeingWrittenIsLeftAlone() {
        let writing = entry(age: 30, complete: false)
        let triage = ShareHandoffInbox.triage([writing], now: now)
        #expect(triage.current == nil)
        #expect(triage.stale.isEmpty)
    }

    @Test func abandonedShareIsDropped() {
        let abandoned = entry(age: ShareHandoffInbox.incompleteGrace + 1, complete: false)
        #expect(ShareHandoffInbox.triage([abandoned], now: now).stale == [abandoned.id])
    }

    @Test func claimedShareIsKeptForAWhile() {
        let fresh = ShareHandoffEntry(id: UUID(), manifest: nil, modifiedAt: now.addingTimeInterval(-60))
        let old = ShareHandoffEntry(
            id: UUID(), manifest: nil, modifiedAt: now.addingTimeInterval(-ShareHandoffInbox.claimedGrace - 1)
        )
        #expect(ShareHandoffInbox.expiredClaims([fresh, old], now: now) == [old.id])
    }

    @Test func emptyInbox() {
        #expect(ShareHandoffInbox.triage([], now: now) == .init(current: nil, stale: []))
    }
}

struct ShareHandoffLinkTests {
    @Test func linkCarriesTheID() {
        let id = UUID()
        let url = ShareHandoffLink.url(for: id)
        #expect(url.scheme == "filetransfer")
        #expect(ShareHandoffLink.isShareLink(url))
        #expect(ShareHandoffLink.handoffID(from: url) == id)
    }

    @Test func widgetLinks_nameTheirAction_andNothingElse() {
        for action in LaunchAction.allCases {
            #expect(LaunchAction(url: action.url) == action)
            #expect(!ShareHandoffLink.isShareLink(action.url))
        }
        #expect(LaunchAction(url: URL(string: "filetransfer://start/everything")!) == nil)
        #expect(LaunchAction(url: URL(string: "https://start/clipboard")!) == nil)
        #expect(LaunchAction(url: ShareHandoffLink.url(for: UUID())) == nil)
    }

    @MainActor @Test func anActionStartedTooEarly_waitsForTheApp() {
        let before = LaunchActionInbox.handler
        defer { LaunchActionInbox.handler = before }
        LaunchActionInbox.handler = nil
        LaunchActionInbox.start(.browser)
        var seen: [LaunchAction] = []
        LaunchActionInbox.handler = { seen.append($0) }
        LaunchActionInbox.start(.clipboard)
        #expect(seen == [.browser, .clipboard])
    }

    @Test func otherLinksAreIgnored() throws {
        let web = try #require(URL(string: "https://example.com/share?id=\(UUID().uuidString)"))
        let otherHost = try #require(URL(string: "filetransfer://settings"))
        #expect(!ShareHandoffLink.isShareLink(web))
        #expect(!ShareHandoffLink.isShareLink(otherHost))
        #expect(ShareHandoffLink.handoffID(from: web) == nil)
    }

    @Test func malformedIDIsStillAShareLink() throws {
        let url = try #require(URL(string: "filetransfer://share?id=nope"))
        #expect(ShareHandoffLink.isShareLink(url))
        #expect(ShareHandoffLink.handoffID(from: url) == nil)
    }
}
