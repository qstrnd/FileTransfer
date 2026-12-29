import CoreUtilities
@testable import Domain
@testable import FileTransfer
import Foundation
import Testing

struct ProtocolVersionTests {
    private func app(_ version: Int, talksTo minimum: Int?) -> PeerIntroduction {
        PeerIntroduction(name: "🦊 Fox", version: version, minimumVersion: minimum)
    }

    @Test(arguments: [
        (2, 2, PeerCompatibility.compatible, PeerCompatibility.compatible),
        // Newer, but still talks to this one.
        (3, 2, .compatible, .compatible),
        (3, 3, .needsUpdateHere, .needsUpdateThere),
        (9, 4, .needsUpdateHere, .needsUpdateThere),
    ])
    func bothSidesAgree(version: Int, minimum: Int, here: PeerCompatibility, there: PeerCompatibility) {
        let own = app(2, talksTo: 2), other = app(version, talksTo: minimum)
        #expect(own.compatibility(with: other) == here)
        #expect(other.compatibility(with: own) == there)
    }

    @Test func anAppThatNamesNoMinimum_talksToAll() {
        #expect(app(2, talksTo: 2).compatibility(with: app(2, talksTo: nil)) == .compatible)
        #expect(app(2, talksTo: nil).compatibility(with: app(3, talksTo: 2)) == .compatible)
        // But it can be too old for the other one.
        #expect(app(3, talksTo: 3).compatibility(with: app(2, talksTo: nil)) == .needsUpdateThere)
        #expect(app(2, talksTo: nil).compatibility(with: app(3, talksTo: 3)) == .needsUpdateHere)
    }

    @Test func thisAppTalksToItself_andToAppsFromBeforeTheMinimum() throws {
        let own = PeerIntroduction(name: "🦉 Owl")
        #expect(own.compatibility(with: own) == .compatible)
        let body = Data(#"{"hello":{"_0":{"name":"🦊 Fox","version":2,"abilities":["lateChecksum"]},"isReconnect":false}}"#.utf8)
        guard case .hello(let fox, _)? = PeerMessage(body: body) else { Issue.record("not understood"); return }
        #expect(fox.minimumVersion == nil)
        #expect(own.compatibility(with: fox) == .compatible && fox.compatibility(with: own) == .compatible)
    }
}

/// What apps of protocol version 2 say and understand, written down. When one
/// of these fails, the change breaks them: don't adapt the text here, see
/// docs/protocol-versions.md.
struct FrozenProtocolTests {
    private static let introduction = PeerIntroduction(name: "🦊 Fox", version: 2, minimumVersion: nil, abilities: [.lateChecksum])

    private static let messages: [PeerMessage] = [
        .hello(introduction, isReconnect: true), .accepted(introduction),
        .incompatible(PeerIntroduction(name: "🦉 Owl", version: 3, minimumVersion: 3, abilities: [])),
        .declined, .cancelled, .bye, .renamed("🐺 Wolf"), .text("hi 👋"), .contact(Data([0, 255])), .ping, .pong,
        .uploadToken("secret"), .abandoned(transferID: "t1"), .received(itemKey: "t1/0/regular", bytes: 5_000_000_000),
        .compareKeys(commitment: Data([1, 2, 3])), .keyNonce(Data([4, 5, 6])), .keysMatch(true), .upload,
        .plainUploads(port: 5000),
    ]

    /// Without a default, so a new message has to be written down too. Add it
    /// to `messages` as well.
    private func frozen(_ message: PeerMessage) -> String {
        switch message {
        case .hello: #"{"hello":{"_0":{"name":"🦊 Fox","version":2,"abilities":["lateChecksum"]},"isReconnect":true}}"#
        case .accepted: #"{"accepted":{"_0":{"name":"🦊 Fox","version":2,"abilities":["lateChecksum"]}}}"#
        case .incompatible: #"{"incompatible":{"_0":{"name":"🦉 Owl","version":3,"minimumVersion":3,"abilities":[]}}}"#
        case .declined: #"{"declined":{}}"#
        case .cancelled: #"{"cancelled":{}}"#
        case .bye: #"{"bye":{}}"#
        case .renamed: #"{"renamed":{"_0":"🐺 Wolf"}}"#
        case .text: #"{"text":{"_0":"hi 👋"}}"#
        case .contact: #"{"contact":{"_0":"AP8="}}"#
        case .ping: #"{"ping":{}}"#
        case .pong: #"{"pong":{}}"#
        case .uploadToken: #"{"uploadToken":{"_0":"secret"}}"#
        case .abandoned: #"{"abandoned":{"transferID":"t1"}}"#
        case .received: #"{"received":{"itemKey":"t1/0/regular","bytes":5000000000}}"#
        case .compareKeys: #"{"compareKeys":{"commitment":"AQID"}}"#
        case .keyNonce: #"{"keyNonce":{"_0":"BAUG"}}"#
        case .keysMatch: #"{"keysMatch":{"_0":true}}"#
        case .upload: #"{"upload":{}}"#
        case .plainUploads: #"{"plainUploads":{"port":5000}}"#
        }
    }

    @Test(arguments: messages) func aMessageStaysAsItIs(_ message: PeerMessage) throws {
        let text = Data(frozen(message).utf8)
        #expect(PeerMessage(body: text) == message, "what they say is understood")

        let framed = try #require(message.framed())
        #expect(Array(framed.prefix(4)) == withUnsafeBytes(of: UInt32(framed.count - 4).bigEndian, Array.init))
        let sent = try JSONSerialization.jsonObject(with: framed.dropFirst(4))
        #expect(try contains(sent, JSONSerialization.jsonObject(with: text)), "they understand what's said")
    }

    /// The introduction as it goes out now: what version 2 reads is in it.
    @Test func thisAppsIntroductionHasEverythingTheyRead() throws {
        let framed = try #require(PeerMessage.hello(PeerIntroduction(name: "🦊 Fox"), isReconnect: true).framed())
        let sent = try #require(JSONSerialization.jsonObject(with: framed.dropFirst(4)) as? [String: [String: Any]])
        let introduction = try #require(sent["hello"]?["_0"] as? [String: Any])
        #expect(introduction["name"] as? String == "🦊 Fox")
        #expect(introduction["version"] as? Int == PeerIntroduction.currentVersion)
        #expect(introduction["minimumVersion"] as? Int == PeerIntroduction.oldestSupportedVersion)
        #expect((introduction["abilities"] as? [String])?.contains("lateChecksum") == true)
    }

    /// Whether `new` has everything `old` has. More is fine: it's skipped.
    private func contains(_ new: Any, _ old: Any) -> Bool {
        guard let old = old as? [String: Any] else { return (new as? NSObject) == (old as? NSObject) }
        guard let new = new as? [String: Any] else { return false }
        return old.allSatisfy { key, value in new[key].map { contains($0, value) } ?? false }
    }

    // MARK: - Uploads

    private static let sender = UUID(uuidString: "0B0E7F3C-5C4B-4E0A-9C61-3D2B8A7F1E55")!
    private static let checksum = String(repeating: "ab", count: 32)

    private static let uploads: [(IncomingTransferItemInfo, [String: String])] = [
        (IncomingTransferItemInfo(transferID: "t1", index: 1, total: 3, payload: .media, kind: .livePhotoStill, fileName: "IMG_1", fileExtension: "heic"), [
            "X-FT-Transfer-ID": "t1", "X-FT-Payload": "media", "X-FT-Index": "1", "X-FT-Total": "3", "X-FT-Kind": "lp",
            "X-FT-Ext": "heic", "X-FT-Name-Hex": "494d475f31",
        ]),
        (IncomingTransferItemInfo(transferID: "t1", index: 1, total: 3, payload: .media, kind: .livePhotoVideo, fileName: nil, fileExtension: "mov"), [
            "X-FT-Transfer-ID": "t1", "X-FT-Payload": "media", "X-FT-Index": "1", "X-FT-Total": "3", "X-FT-Kind": "lpv", "X-FT-Ext": "mov",
        ]),
        (IncomingTransferItemInfo(transferID: "t2", index: 0, total: 1, payload: .file, kind: .regular, fileName: "ü.zip", fileExtension: "zip", isFolder: true), [
            "X-FT-Transfer-ID": "t2", "X-FT-Payload": "file", "X-FT-Index": "0", "X-FT-Total": "1",
            "X-FT-Ext": "zip", "X-FT-Name-Hex": "c3bc2e7a6970", "X-FT-Folder": "1",
        ]),
    ]

    @Test(arguments: uploads.indices) func theHeadersOfAnUploadStayAsTheyAre(_ index: Int) throws {
        let (item, headers) = Self.uploads[index]
        for checksum in [Self.checksum, nil] {
            var frozen = headers
            frozen["X-FT-Sender-ID"] = Self.sender.uuidString
            frozen["X-FT-SHA256"] = checksum

            let sent = TransferHTTPHeaders.encode(item: item, senderID: Self.sender, sha256Hex: checksum)
            for (name, value) in frozen { #expect(sent[name]?.lowercased() == value.lowercased(), "\(name)") }

            let read = try #require(TransferHTTPHeaders.decode(frozen))
            #expect(read.item.transferID == item.transferID && read.item.index == item.index && read.item.total == item.total)
            #expect(read.item.payload == item.payload && read.item.kind == item.kind)
            #expect(read.item.fileName == item.fileName && read.item.fileExtension == item.fileExtension)
            #expect((read.item.isFolder ?? false) == (item.isFolder ?? false))
            #expect(read.senderID == Self.sender && read.sha256Hex == checksum)
        }
    }

    @Test func theHeadersForPiecesStayAsTheyAre() {
        #expect(TransferHTTPHeaders.auth == "X-FT-Auth")
        #expect(TransferHTTPHeaders.resumes == "X-FT-Resumes")
        #expect(TransferHTTPHeaders.part == "X-FT-Part")
        #expect(TransferHTTPHeaders.partSHA256 == "X-FT-Part-SHA256")
        #expect(TransferHTTPHeaders.size == "X-FT-Size")
        #expect(TransferHTTPHeaders.missing == "X-FT-Missing")
        let part = FilePart(range: 0..<10, size: 25, sha256Hex: Self.checksum)
        #expect(part.text == "0-10/25" && FilePart(text: "0-10/25", sha256Hex: Self.checksum) == part)
        #expect(ByteRangeSet([0..<10, 20..<25]).text == "0-10,20-25")
        #expect(ByteRangeSet(text: "0-10,20-25", size: 25) == ByteRangeSet([0..<10, 20..<25]))
    }
}
