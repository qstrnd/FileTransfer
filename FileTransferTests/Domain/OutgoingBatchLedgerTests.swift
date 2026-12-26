@testable import Domain
@testable import FileTransfer
import Foundation
import Testing
@testable import TransferFeature

struct OutgoingBatchLedgerTests {
    private let fox = "🦊 Fox"
    private let fish = "🐟 Fish"

    @Test func peerGettingEveryItem_isDelivered() {
        var ledger = OutgoingBatchLedger(itemsPerPeer: 2)
        let attempt = ledger.begin([fox, fish])
        ledger.record(success: true, for: fox, attempt: attempt)
        ledger.record(success: true, for: fox, attempt: attempt)
        ledger.record(success: true, for: fish, attempt: attempt)
        ledger.record(success: false, for: fish, attempt: attempt)

        #expect(ledger.delivered == [fox])
        #expect(ledger.retryablePeers == [fish])
    }

    @Test func outcomesOfAnEarlierAttempt_areIgnored() {
        var ledger = OutgoingBatchLedger(itemsPerPeer: 1)
        let first = ledger.begin([fox])
        ledger.endAttempt()

        let counted = ledger.record(success: true, for: fox, attempt: first)
        #expect(!counted)
        #expect(ledger.delivered.isEmpty)
    }

    @Test func outcomesBeyondTheItemCount_areIgnored() {
        var ledger = OutgoingBatchLedger(itemsPerPeer: 1)
        let attempt = ledger.begin([fox])
        let failure = ledger.record(success: false, for: fox, attempt: attempt)
        let lateSuccess = ledger.record(success: true, for: fox, attempt: attempt)
        #expect(failure)
        #expect(!lateSuccess, "a late success can't overturn the count")
        #expect(ledger.delivered.isEmpty)
    }

    @Test func retryThatSucceeds_clearsTheFailure() {
        var ledger = OutgoingBatchLedger(itemsPerPeer: 1)
        let first = ledger.begin([fox, fish])
        ledger.record(success: true, for: fox, attempt: first)
        ledger.record(success: false, for: fish, attempt: first)

        let retry = ledger.begin([fish])
        #expect(ledger.retryablePeers.isEmpty, "a retry in flight isn't retryable")
        ledger.record(success: true, for: fish, attempt: retry)

        #expect(ledger.delivered == [fox, fish], "the first attempt's delivery is kept")
        #expect(ledger.retryablePeers.isEmpty)
    }
}
