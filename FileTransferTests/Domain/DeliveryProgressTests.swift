@testable import Domain
@testable import FileTransfer
import Foundation
import Testing

struct DeliveryProgressTests {
    private let start = ContinuousClock.now

    /// The bug: a photo counted as sent the moment it was handed to the system.
    @Test func whatWasSentIsNotShownWhileTheReceiverReports() {
        var delivery = DeliveryProgress(now: start)
        #expect(delivery.sent(100, now: start + .milliseconds(200)) == nil)
        #expect(delivery.received(30, of: 100, now: start + .milliseconds(900)) == 30)
        #expect(delivery.sent(100, now: start + .milliseconds(1_800)) == nil)
    }

    @Test func aQuietReceiverLeavesWhatWasSent() {
        var delivery = DeliveryProgress(now: start)
        #expect(delivery.sent(40, now: start + .milliseconds(1_100)) == 40)
        _ = delivery.received(50, of: 100, now: start + .seconds(2))
        #expect(delivery.sent(80, now: start + .milliseconds(3_100)) == 80)
    }

    @Test func aReportStaysWithinTheFile() {
        var delivery = DeliveryProgress(now: start)
        #expect(delivery.received(500, of: 100, now: start) == 100)
        #expect(delivery.received(-5, of: 100, now: start) == 0)
    }

    @Test func reportsAreSpacedOut() {
        var pace = ReportPace()
        let due = (0..<50).filter { pace.isDue(now: start + .milliseconds($0 * 10)) }
        #expect(due == [0, 10, 20, 30, 40])
    }
}
