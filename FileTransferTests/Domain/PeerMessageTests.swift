@testable import Domain
@testable import FileTransfer
import Foundation
import Testing

struct PeerMessageTests {
    @Test func messagesSurviveTheTrip() throws {
        let all: [PeerMessage] = [
            .hello(PeerIntroduction(name: "🦊 Fox"), isReconnect: true), .accepted(PeerIntroduction(name: "🐟")), .incompatible(PeerIntroduction(name: "🐟")), .renamed("🐺"),
            .declined, .cancelled, .bye, .text("héllo\n👋"), .contact(Data([0, 255])), .ping, .pong,
            .uploadToken("t"), .abandoned(transferID: "x"), .upload,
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
        #expect(fox.version == 9 && fox.has(.lateChecksum))
    }

    @Test func anOversizedMessageIsNotSent() {
        #expect(PeerMessage.text(String(repeating: "a", count: PeerMessage.maxBytes)).framed() == nil)
    }

    @Test func namesAreCleaned() {
        #expect(PeerMessage.cleanName("  🦊 Clever\u{0} \nFox ") == "🦊 Clever Fox")
        #expect(PeerMessage.cleanName("👨‍👩‍👧 Family") == "👨‍👩‍👧 Family")
        #expect(PeerMessage.cleanName(String(repeating: "x", count: 500)).count == PeerMessage.maxNameLength)
    }

}
