import CoreNetworking
import CoreUtilities
@testable import DataExchange
@testable import Domain
import Foundation
import Testing

/// Whatever another device sends, reading it neither crashes nor gives values
/// outside their limits. The damage is random but the same in every run.
struct HostileDataTests {
    private struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    private static let nasty = [
        "", "-1", "0", "9223372036854775807", "9223372036854775808", "-9223372036854775808", "1e999", "../../x", "\u{0}", "\r\n\r\n",
        "🦊", "null", "{}", "[", "%00", "0-0", "5-2", "0-9223372036854775807", "\u{202E}gpj.exe",
    ]

    private static func damaged(_ data: Data, _ dice: inout Dice) -> Data {
        var bytes = [UInt8](data)
        for _ in 0...Int.random(in: 0..<4, using: &dice) {
            let at = bytes.isEmpty ? 0 : Int.random(in: 0..<bytes.count, using: &dice)
            switch Int.random(in: 0..<5, using: &dice) {
            case 0 where !bytes.isEmpty: bytes[at] = UInt8.random(in: 0...255, using: &dice)
            case 1 where !bytes.isEmpty: bytes.removeSubrange(at..<Int.random(in: at...bytes.count, using: &dice))
            case 2: bytes.insert(contentsOf: nasty.randomElement(using: &dice)!.utf8, at: at)
            case 3: bytes.insert(contentsOf: (0..<Int.random(in: 0..<20, using: &dice)).map { _ in UInt8.random(in: 0...255, using: &dice) }, at: at)
            default: bytes.insert(contentsOf: bytes[at..<min(bytes.count, at + 30)], at: at)
            }
        }
        return Data(bytes)
    }

    @Test func messages() throws {
        var dice = Dice(state: 1), understood = 0
        let all: [PeerMessage] = [
            .hello(PeerIntroduction(name: "🦊 Fox"), isReconnect: true), .accepted(PeerIntroduction(name: "🐟")), .incompatible(PeerIntroduction(name: "🐟")), .renamed("🐺"), .declined,
            .cancelled, .bye, .text("héllo"), .contact(Data([0, 255])), .ping, .pong, .uploadToken("t"), .abandoned(transferID: "x"),
            .received(itemKey: "a/0/regular", bytes: 5), .upload,
        ]
        for message in all {
            let framed = try #require(message.framed())
            for _ in 0..<2_000 {
                let bytes = Self.damaged(framed, &dice)
                // Whoever reads it refuses more than `maxBytes`.
                #expect(PeerMessage.length(fromPrefix: bytes.prefix(4)) >= 0)
                if PeerMessage(body: bytes.dropFirst(4)) != nil { understood += 1 }
            }
        }
        #expect(understood > 0, "some damage is harmless, or nothing was tested")
        for _ in 0..<5_000 {
            #expect(PeerMessage.cleanName(String(decoding: Self.damaged(Data("🦊 Fox".utf8), &dice), as: UTF8.self)).count <= PeerMessage.maxNameLength)
        }
    }

    @Test func uploadHeaders() {
        var dice = Dice(state: 2), understood = 0
        let item = IncomingTransferItemInfo(
            transferID: "abc", index: 0, total: 3, payload: .file, kind: .regular, fileName: "a.pdf", fileExtension: "pdf")
        let good = TransferHTTPHeaders.encode(item: item, senderID: UUID(), sha256Hex: String(repeating: "a", count: 64))
        let keys = good.keys.sorted()
        for _ in 0..<20_000 {
            var headers = good
            let key = keys.randomElement(using: &dice)!
            headers[key] = Bool.random(using: &dice)
                ? Self.nasty.randomElement(using: &dice)! : String(decoding: Self.damaged(Data(good[key]!.utf8), &dice), as: UTF8.self)
            guard let decoded = TransferHTTPHeaders.decode(headers) else { continue }
            understood += 1
            let item = decoded.item
            #expect(item.index >= 0 && item.index < item.total && item.total <= TransferHTTPHeaders.maxItemsPerTransfer)
            for part in [item.transferID, item.fileName ?? "", item.fileExtension] {
                #expect(!part.contains("/") && !part.contains("\u{0}") && part != ".." && part.utf8.count <= 255)
            }
        }
        #expect(understood > 0)
    }

    @Test func rangesPiecesAndAnswers() {
        var dice = Dice(state: 3)
        let sum = String(repeating: "a", count: 64)
        for _ in 0..<20_000 {
            let part = FilePart(text: String(decoding: Self.damaged(Data("0-100/300".utf8), &dice), as: UTF8.self), sha256Hex: sum)
            if let part { #expect(part.range.lowerBound >= 0 && part.range.upperBound <= part.size) }
            let ranges = ByteRangeSet(text: String(decoding: Self.damaged(Data("0-100,200-300".utf8), &dice), as: UTF8.self), size: 300)
            if let ranges { #expect((0...300).contains(ranges.count)) }
            _ = PeerChannel.Answer(Self.damaged(Data("HTTP/1.1 200 OK\r\nX-FT-Missing: 0-5\r\n\r\n".utf8), &dice))
            let head = HTTPRequestHead(parsing: Self.damaged(Data("PUT /v1/transfer HTTP/1.1\r\nContent-Length: 42\r\nA: b\r\n".utf8), &dice))
            if let length = head?.contentLength { #expect(length >= 0) }
        }
    }
}
