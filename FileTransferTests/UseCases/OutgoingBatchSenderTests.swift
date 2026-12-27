@testable import CoreSystemInterfaces
@testable import Domain
@testable import FileTransfer
import Foundation
import OSLog
import Testing
@testable import TransferFeature

// MARK: - Fakes

@MainActor
private final class FakeTransport {
    /// Devices nothing can be sent to (the send returns no progress).
    var unreachable: Set<Peer.ID> = []
    private(set) var sends: [Peer.ID] = []
    private(set) var progresses: [Peer.ID: [Progress]] = [:]
    private var completions: [Peer.ID: [OutgoingBatchSender.ItemCompletion]] = [:]
    let itemsPerPeer: Int

    init(itemsPerPeer: Int) { self.itemsPerPeer = itemsPerPeer }

    func send(_ peer: Peer, _ onItem: @escaping OutgoingBatchSender.ItemCompletion) -> [Progress] {
        sends.append(peer.id)
        guard !unreachable.contains(peer.id) else { return [] }
        let items = (0..<itemsPerPeer).map { _ in Progress(totalUnitCount: 100) }
        progresses[peer.id] = items
        completions[peer.id] = Array(repeating: onItem, count: itemsPerPeer)
        return items
    }

    /// Reports one outcome per item for `peer`, in order.
    func finish(_ peer: Peer, _ results: [Bool]) {
        let pending = completions[peer.id] ?? []
        completions[peer.id] = []
        for (completion, ok) in zip(pending, results) {
            completion(ok ? .success(()) : .failure(.connectionFailed("reset")))
        }
    }
}

private final class SpyHistory: TransferHistoryGate, @unchecked Sendable {
    private(set) var records: [TransferRecord] = []
    func add(_ record: TransferRecord) { records.append(record) }
    func delete(_ id: UUID) { records.removeAll { $0.id == id } }
}

private final class SpyCache: AttachmentCacheGate, @unchecked Sendable {
    private(set) var deleted: [UUID] = []
    func cache(_ urls: [URL], names: [String?], forRecord id: UUID) async -> [URL] { urls }
    func fileBytes(for urls: [URL]) -> Int64 { 0 }
    func delete(recordID id: UUID) { deleted.append(id) }
}

@MainActor
private final class SpyHaptics: HapticsGate {
    private(set) var heavyCount = 0
    private(set) var successCount = 0
    func light() {}
    func heavy() { heavyCount += 1 }
    func success() { successCount += 1 }
    func warning() {}
}

// MARK: - Tests

@MainActor
struct OutgoingBatchSenderTests {
    private let fox = Peer(displayName: "🦊 Fox", deviceID: UUID())
    private let fish = Peer(displayName: "🐟 Fish", deviceID: UUID())

    private struct Harness {
        let sender: OutgoingBatchSender
        let transport: FakeTransport
        let history: SpyHistory
        let cache: SpyCache
        let haptics: SpyHaptics
        let recordID = UUID()
    }

    private func makeHarness(itemsPerPeer: Int = 2) -> Harness {
        let history = SpyHistory()
        let cache = SpyCache()
        let haptics = SpyHaptics()
        let sender = OutgoingBatchSender(
            history: history, attachmentCache: cache, haptics: haptics,
            log: Logger(subsystem: "tests", category: "OutgoingBatchSender")
        )
        return Harness(sender: sender, transport: FakeTransport(itemsPerPeer: itemsPerPeer),
                       history: history, cache: cache, haptics: haptics)
    }

    /// Polls `condition`; counts polls rather than reading the clock, so a
    /// stalled test process pauses the budget instead of spending it.
    private func waitUntil(timeout: Duration = .seconds(5), _ condition: () -> Bool) async -> Bool {
        let interval = Duration.milliseconds(20)
        for _ in 0..<Int(timeout / interval) {
            if condition() { return true }
            try? await Task.sleep(for: interval)
        }
        return condition()
    }

    private func start(_ h: Harness, to peers: [Peer]) async {
        let transport = h.transport
        let recordID = h.recordID
        h.sender.start(
            to: peers, itemsPerPeer: transport.itemsPerPeer, recordID: recordID,
            makeRecord: { TransferRecord(id: recordID, peers: peers, direction: .sent, type: .file, detail: "x") },
            send: { peer, onItem in transport.send(peer, onItem) }
        )
        // Let the history record be built and added.
        for _ in 0..<10 { await Task.yield() }
    }

    // MARK: Success

    @Test func allDelivered_closesOnItsOwn() async {
        let h = makeHarness()
        await start(h, to: [fox])
        h.transport.finish(fox, [true, true])

        #expect(h.sender.transfer?.isComplete == true)
        #expect(h.haptics.successCount == 1)
        #expect(h.history.records.count == 1)
        #expect(await waitUntil { h.sender.transfer == nil })
    }

    // MARK: How it ended

    @Test func onEnd_tellsSuccessFailureAndCancelApart() async {
        let h = makeHarness()
        var ends: [SendOutcome] = []
        h.sender.onEnd = { outcome, _ in ends.append(outcome) }

        await start(h, to: [fox, fish])
        h.transport.finish(fox, [true, true])
        #expect(ends.isEmpty, "the other device is still receiving")
        h.transport.finish(fish, [true, true])
        #expect(ends == [.sent])

        await start(h, to: [fox])
        h.transport.finish(fox, [true, false])
        #expect(ends == [.sent, .failed])
        h.sender.cancel()
        #expect(ends == [.sent, .failed], "it had ended already")

        await start(h, to: [fox])
        h.sender.cancel()
        #expect(ends == [.sent, .failed, .cancelled])
    }

    // MARK: Interrupted sends

    @Test func aPausedSend_saysSoUntilItGoesOn() async throws {
        let h = makeHarness()
        await start(h, to: [fox])
        let items = try #require(h.transport.progresses[fox.id])
        items.forEach { $0.pause() }
        #expect(await waitUntil { h.sender.transfer?.isPaused == true })
        // One item on its way again is enough.
        items[0].resume()
        #expect(await waitUntil { h.sender.transfer?.isPaused == false })
    }

    @Test func aSendFromAnEarlierLaunch_isShownWithoutASecondRecord() async {
        let h = makeHarness()
        let transport = h.transport
        h.sender.resume(to: fox) { peer, onItem in transport.send(peer, onItem) }
        #expect(h.sender.transfer?.totalItems == 2)
        transport.finish(fox, [true, true])
        #expect(h.sender.transfer?.isComplete == true)
        #expect(h.history.records.isEmpty)
        #expect(await waitUntil { h.sender.transfer == nil })
    }

    @Test func nothingLeftToSend_showsNothing() {
        let h = makeHarness()
        h.sender.resume(to: fox) { _, _ in [] }
        #expect(h.sender.transfer == nil)
    }

    // MARK: Cancel

    @Test func cancel_stopsEveryItemAndRemovesTheRecord() async {
        let h = makeHarness()
        await start(h, to: [fox, fish])

        h.sender.cancel()

        let all = h.transport.progresses.values.flatMap { $0 }
        #expect(all.count == 4)
        #expect(all.filter(\.isCancelled).count == 4)
        #expect(h.sender.transfer == nil)
        #expect(h.history.records.isEmpty, "nothing reached anyone, so nothing was sent")
        #expect(h.cache.deleted == [h.recordID])
    }

    @Test func cancel_keepsTheRecordWhenADeviceGotEverything() async {
        let h = makeHarness()
        await start(h, to: [fox, fish])
        h.transport.finish(fox, [true, true])

        h.sender.cancel()

        #expect(h.history.records.count == 1)
        #expect(h.cache.deleted.isEmpty)
    }

    @Test func cancelBeforeTheRecordIsBuilt_neverAddsIt() async {
        let h = makeHarness()
        let transport = h.transport
        let recordID = h.recordID
        h.sender.start(
            to: [fox], itemsPerPeer: 2, recordID: recordID,
            makeRecord: { TransferRecord(id: recordID, peers: [], direction: .sent, type: .file, detail: "x") },
            send: { peer, onItem in transport.send(peer, onItem) }
        )
        h.sender.cancel()
        for _ in 0..<10 { await Task.yield() }

        #expect(h.history.records.isEmpty)
        #expect(h.cache.deleted == [recordID])
    }

    @Test func outcomesArrivingAfterCancel_areIgnored() async {
        let h = makeHarness()
        await start(h, to: [fox])
        h.sender.cancel()
        h.transport.finish(fox, [false, false])

        #expect(h.sender.transfer == nil)
        #expect(h.haptics.heavyCount == 0)
    }

    // MARK: Failure and retry

    @Test func failure_staysOpenAndOffersRetryForThatDeviceOnly() async throws {
        let h = makeHarness()
        await start(h, to: [fox, fish])
        h.transport.finish(fox, [true, true])
        h.transport.finish(fish, [true, false])

        #expect(h.sender.transfer?.isComplete == true)
        #expect(h.sender.transfer?.failures == 1)
        #expect(h.sender.retryablePeerIDs == [fish.id])
        #expect(h.haptics.heavyCount == 1)
        try await Task.sleep(for: .seconds(1.7))
        #expect(h.sender.transfer != nil, "a failure waits for Retry or Close")
    }

    @Test func retry_resendsTheWholeBatchToFailedConnectedDevices() async {
        let h = makeHarness()
        await start(h, to: [fox, fish])
        h.transport.finish(fox, [true, true])
        h.transport.finish(fish, [false, true])

        h.sender.retry(connected: [fox, fish])

        #expect(h.transport.sends == [fox.id, fish.id, fish.id])
        #expect(h.sender.transfer?.peerCount == 1)
        #expect(h.sender.transfer?.isComplete == false)

        h.transport.finish(fish, [true, true])
        #expect(h.sender.transfer?.failures == 0)
        #expect(h.sender.retryablePeerIDs.isEmpty)
        #expect(h.history.records.count == 1, "a retry adds no second record")
    }

    @Test func retry_skipsDevicesNoLongerConnected() async {
        let h = makeHarness()
        await start(h, to: [fish])
        h.transport.finish(fish, [false, false])

        h.sender.retry(connected: [fox])

        #expect(h.transport.sends == [fish.id])
        #expect(h.sender.transfer?.failures == 2, "still showing the failure")
    }

    @Test func unreachableDevice_failsAtOnce() async {
        let h = makeHarness()
        h.transport.unreachable = [fish.id]
        await start(h, to: [fish])

        #expect(h.sender.transfer?.isComplete == true)
        #expect(h.sender.transfer?.failures == 2)
        #expect(h.sender.retryablePeerIDs == [fish.id])
    }

    @Test func close_keepsTheRecordOfAFailedSend() async {
        let h = makeHarness()
        await start(h, to: [fish])
        h.transport.finish(fish, [false, false])

        h.sender.dismiss()

        #expect(h.sender.transfer == nil)
        #expect(h.history.records.count == 1, "kept so it can be sent again from history")
    }
}
