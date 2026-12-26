@testable import Domain
@testable import FileTransfer
import Foundation
import Testing
@testable import TransferFeature

@MainActor
struct SharedLinkTests {

    @Test(arguments: [
        "https://www.apple.com",
        "http://example.com/path?q=1#top",
        "  https://example.com/a  \n",
        "HTTPS://EXAMPLE.COM",
        "https://192.168.1.10:8080/status",
    ])
    func singleWebURL_isALink(_ text: String) {
        #expect(SharedLink.url(in: text) != nil)
    }

    @Test(arguments: [
        "",
        "   ",
        "hello",
        "see https://example.com",
        "https://example.com and more",
        "https://a.com\nhttps://b.com",
        "example.com",
        "www.example.com",
        "ftp://example.com/file",
        "file:///etc/passwd",
        "javascript:alert(1)",
        "tel:+15551234567",
        "fb://profile/1",
        "https://",
        "https:///path",
    ])
    func anythingElse_isNotALink(_ text: String) {
        #expect(SharedLink.url(in: text) == nil)
    }

    @Test func nilText_isNotALink() {
        #expect(SharedLink.url(in: nil) == nil)
    }

    @Test func detectedURL_isTrimmed() {
        #expect(SharedLink.url(in: " https://example.com/x \n")?.absoluteString == "https://example.com/x")
    }

    @Test func isOpenable_onlyWebURLsWithAHost() {
        #expect(SharedLink.isOpenable(URL(string: "https://example.com")!))
        #expect(SharedLink.isOpenable(URL(string: "http://example.com")!))
        #expect(!SharedLink.isOpenable(URL(string: "file:///tmp/x")!))
        #expect(!SharedLink.isOpenable(URL(string: "tel:123")!))
        #expect(!SharedLink.isOpenable(URL(string: "myapp://open")!))
    }

    @Test func message_exposesItsLink() {
        #expect(TransferMessage(senderName: "🦊 Fox", text: "https://example.com").link != nil)
        #expect(TransferMessage(senderName: "🦊 Fox", text: "hi there").link == nil)
    }

    @Test func record_linkOnlyForTextTransfers() {
        let text = TransferRecord(peerEmoji: "🦊", peerName: "Fox", direction: .received, type: .text, detail: "https://example.com")
        let file = TransferRecord(peerEmoji: "🦊", peerName: "Fox", direction: .received, type: .file, detail: "https://example.com")
        let plain = TransferRecord(peerEmoji: "🦊", peerName: "Fox", direction: .sent, type: .text, detail: "a note")
        #expect(text.link?.absoluteString == "https://example.com")
        #expect(file.link == nil)
        #expect(plain.link == nil)
    }

    @Test func pastedText_singleURLBecomesALink() {
        #expect(PasteboardShareContent.fromText("https://example.com") == .link(URL(string: "https://example.com")!))
        #expect(PasteboardShareContent.fromText("read https://example.com") == .text("read https://example.com"))
        #expect(PasteboardShareContent.fromText("file:///tmp/a") == .text("file:///tmp/a"))
    }
}
