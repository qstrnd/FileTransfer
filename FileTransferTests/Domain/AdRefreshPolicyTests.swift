@testable import AdsFeature
@testable import FileTransfer
import Foundation
import Testing

struct AdRefreshPolicyTests {
    private let now = Date(timeIntervalSince1970: 1_000_000)

    @Test func theFirstAdIsDueAtOnce() {
        #expect(AdRefreshPolicy.needsAd(hasAd: false, lastAttempt: nil, now: now))
    }

    @Test(arguments: [(false, 30.0, false), (false, 60, true), (true, 60, false), (true, 299, false), (true, 300, true)])
    func laterAdsWait(hasAd: Bool, elapsed: TimeInterval, due: Bool) {
        #expect(AdRefreshPolicy.needsAd(hasAd: hasAd, lastAttempt: now - elapsed, now: now) == due)
    }

    @Test func aClockSetBackDoesNotBlockAds() {
        #expect(AdRefreshPolicy.needsAd(hasAd: true, lastAttempt: now + 3600, now: now))
    }
}
