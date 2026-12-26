@testable import Domain
@testable import FileTransfer
import Foundation
import Testing

struct PeerMessageTests {
    private func header(
        id: String = "abc123", index: Int = 0, total: Int = 1, payload: IncomingTransferItemInfo.Payload = .file,
        name: String? = "a.pdf", ext: String = "pdf", bytes: Int64 = 10
    ) -> PeerFileHeader {
        PeerFileHeader(IncomingTransferItemInfo(
            transferID: id, index: index, total: total, payload: payload, kind: .regular, fileName: name, fileExtension: ext
        ), bytes: bytes)
    }

    @Test func messagesSurviveTheTrip() throws {
        let all: [PeerMessage] = [
            .hello(PeerIntroduction(name: "🦊 Fox"), isReconnect: true), .accepted(PeerIntroduction(name: "🐟")), .renamed("🐺"),
            .declined, .cancelled, .bye, .text("héllo\n👋"), .contact(Data([0, 255])), .ping, .pong,
            .uploadToken("t"), .abandoned(transferID: "x"), .file(header()), .fileStored,
        ]
        for message in all {
            let framed = try #require(message.framed())
            #expect(PeerMessage.length(fromPrefix: framed.prefix(4)) == framed.count - 4)
            #expect(PeerMessage(body: framed.dropFirst(4)) == message)
        }
    }

    @Test func aMessageFromALaterVersionIsSkipped() {
        #expect(PeerMessage(body: Data(#"{"somethingNew":{"_0":1}}"#.utf8)) == nil)
        #expect(PeerMessage(body: Data([0xFF, 0x00])) == nil)
    }

    /// So one of the two can be updated before the other.
    @Test func aLaterVersionCanIntroduceItself() throws {
        let body = Data(#"{"hello":{"_0":{"name":"🦊 Fox","version":9,"abilities":["lateChecksum","telepathy"],"mood":"good"},"isReconnect":false}}"#.utf8)
        guard case .hello(let fox, false)? = PeerMessage(body: body) else { Issue.record("not understood"); return }
        #expect(fox.version == 9 && fox.has(.lateChecksum) && !fox.has(.continuedFiles))
    }

    @Test func anOversizedMessageIsNotSent() {
        #expect(PeerMessage.text(String(repeating: "a", count: PeerMessage.maxBytes)).framed() == nil)
    }

    @Test func namesAreCleaned() {
        #expect(PeerMessage.cleanName("  🦊 Clever\u{0} \nFox ") == "🦊 Clever Fox")
        #expect(PeerMessage.cleanName("👨‍👩‍👧 Family") == "👨‍👩‍👧 Family")
        #expect(PeerMessage.cleanName(String(repeating: "x", count: 500)).count == PeerMessage.maxNameLength)
    }

    @Test func aFileHeaderCannotEscapeItsFolder() {
        #expect(header(name: "../../Library/x.plist").item?.fileName == "_.._Library_x.plist")
        #expect(header(ext: "../sh").item?.fileExtension == "bin")
        #expect(header(id: "../../a").item == nil)
    }

    @Test func aFileHeaderThatMakesNoSenseIsRefused() {
        #expect(header(index: 1, total: 1).item == nil)
        #expect(header(index: -1).item == nil)
        #expect(header(total: 1_000_000).item == nil)
        #expect(header(bytes: -1).item == nil)
        #expect(header(name: nil).item == nil)
        #expect(header(payload: .media, name: nil).item != nil)
    }
}
