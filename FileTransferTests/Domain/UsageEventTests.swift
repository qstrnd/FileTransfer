@testable import Domain
import Testing

struct UsageEventTests {
    private static let all: [UsageEvent] = [
        .storyEnded(skippedAt: nil), .storyEnded(skippedAt: "send"), .networkChecked(isReachable: true), .profileCreated,
        .connected(.accepted), .browserPageOpened, .browserJoined(system: "Android"), .browserJoined(system: nil),
        .sendStarted(.folder, items: 1, to: .both, from: .shareSheet), .sendEnded(.failed, bytes: 5),
        .historyChanged(.week), .autoConnectChanged(.off), .removeAdsOpened, .removeAdsBought,
    ]

    /// The service refuses other characters, and a whole batch with them.
    @Test(arguments: all) func namesAreOnesTheServiceTakes(_ event: UsageEvent) {
        for name in [event.name] + event.details.keys {
            #expect(name.wholeMatch(of: /[A-Za-z0-9._-]+/) != nil)
            #expect(!name.hasPrefix("TelemetryDeck"), "reserved")
        }
    }

    @Test(arguments: [(1, "1"), (2, "2-10"), (10, "2-10"), (11, "11+")])
    func countsAreRanges(count: Int, range: String) { #expect(UsageEvent.range(ofItems: count) == range) }

    @Test(arguments: [(0.0, "under 10 MB"), (10_000_000, "10-100 MB"), (999_999_999, "100 MB-1 GB"), (6e9, "over 1 GB")])
    func sizesAreRanges(bytes: Double, range: String) { #expect(UsageEvent.range(ofBytes: bytes) == range) }
}
