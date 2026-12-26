@testable import CoreNetworking
@testable import CoreUtilities
@testable import Domain
@testable import FileTransfer
import Foundation
import Testing

@MainActor
struct BrowserAccessRulesTests {

    // MARK: - Browser names

    @Test(arguments: [
        ("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0 Safari/537.36", "Chrome", "Windows"),
        ("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0 Safari/537.36 Edg/130.0", "Edge", "Windows"),
        ("Mozilla/5.0 (Linux; Android 15; K) AppleWebKit/537.36 (KHTML, like Gecko) SamsungBrowser/27.0 Chrome/125.0 Mobile Safari/537.36", "Samsung Internet", "Android"),
        ("Mozilla/5.0 (X11; Linux x86_64; rv:130.0) Gecko/20100101 Firefox/130.0", "Firefox", "Linux"),
        ("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1", "Safari", "iPhone"),
        ("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15", "Safari", "Mac"),
        ("curl/8.7", nil, nil),
    ] as [(String, String?, String?)])
    func browser(_ userAgent: String, _ browser: String?, _ system: String?) {
        #expect(BrowserDescription(userAgent: userAgent) == BrowserDescription(browser: browser, system: system))
    }

    @Test func aMacWithATouchScreenIsAnIPad() {
        let agent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 Version/18.0 Safari/605.1.15"
        #expect(BrowserDescription(userAgent: agent, hasTouch: true).system == "iPad")
        #expect(BrowserDescription(userAgent: "Windows NT 10.0", hasTouch: true).system == "Windows")
    }

    // MARK: - The name a visitor starts with

    @Test(arguments: [
        ("Annas-iPhone.fritz.box", "Annas iPhone"),
        ("Galaxy-S24.lan", "Galaxy S24"),
        ("MacBook-Pro-2.local.", "MacBook Pro 2"),
        ("DESKTOP-4F7K2A1.home", "DESKTOP-4F7K2A1"),
        ("a-name-that-goes-on-and-on-and-on", "a name that goes on and"),
        ("192-168-1-5.lan", nil), ("ip-10-0-0-5.internal", nil), ("dhcp-24.lan", nil), ("192.168.1.5", nil),
        ("a4b1c2d3e4f5.lan", nil), ("android-3f2a9c41d8e0b7aa", nil), ("android.lan", nil),
        ("9f3c2a10-1b2c-4d5e-8f90-123456789abc.local", nil),
        ("localhost", nil), ("xn--mller-kva.lan", nil), ("", nil), ("...", nil),
    ] as [(String, String?)])
    func networkName(_ raw: String, _ expected: String?) {
        #expect(VisitorName.readable(raw) == expected)
    }

    @Test func withoutANetworkNameTheKindOfDeviceIsProposed() {
        #expect(VisitorName.proposed(networkName: nil, browser: .init(browser: "Chrome", system: "Windows")) == "Windows PC")
        #expect(VisitorName.proposed(networkName: "10-0-0-5.lan", browser: .init(browser: "Safari", system: "iPhone")) == "iPhone")
        #expect(VisitorName.proposed(networkName: "Annas-iPhone.lan", browser: .init(browser: "Safari", system: "iPhone")) == "Annas iPhone")
        #expect(VisitorName.proposed(networkName: nil, browser: .init(browser: nil, system: nil)) == nil)
    }

    // MARK: - What the page shows

    private let joined = Date(timeIntervalSince1970: 10_000)

    private func text(_ text: String, at offset: TimeInterval) -> BrowserPageEntry {
        BrowserPageEntry(id: UUID(), date: joined.addingTimeInterval(offset), isReceived: true, emoji: "🐟", kind: .text, text: text, files: [])
    }

    private func record(_ text: String, peer: String, at offset: TimeInterval) -> TransferRecord {
        TransferRecord(peers: [Peer(displayName: peer)], date: joined.addingTimeInterval(offset), direction: .sent, type: .text, detail: text)
    }

    @Test func sharedOnlyNeverIncludesTheHistory() {
        let page = BrowserPageEntry.page(
            own: [text("for you", at: 5)], history: [record("private", peer: "🦊 Fox", at: -5)],
            scope: .sharedOnly, names: ["🦉 Owl"], joined: joined, size: { _ in nil }
        )
        #expect(page.map(\.text) == ["for you"])
    }

    @Test func allHistoryShowsEverythingOnceNewestFirst() {
        let page = BrowserPageEntry.page(
            own: [text("for you", at: 5)],
            history: [
                record("for you", peer: "🦉 Owl", at: 5),
                record("to a fox", peer: "🦊 Fox", at: 9),
                // Another visitor, before this one, went by the same name.
                record("older", peer: "🦉 Owl", at: -60),
            ],
            scope: .allHistory, names: ["🦉 Owl"], joined: joined, size: { _ in nil }
        )
        #expect(page.map(\.text) == ["to a fox", "for you", "older"])
    }

    @Test func recordsWhoseFilesAreGoneAreLeftOut() {
        let record = TransferRecord(
            peers: [Peer(displayName: "🦊 Fox")], direction: .received, type: .file, detail: "a.pdf",
            attachmentURLs: [URL(fileURLWithPath: "/gone/a.pdf")]
        )
        #expect(BrowserPageEntry(record: record, size: { _ in nil }) == nil)
        #expect(BrowserPageEntry(record: record, size: { _ in 12 })?.files.first?.size == 12)
    }
}
