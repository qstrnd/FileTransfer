@testable import CoreSystemInterfaces
@testable import Domain
@testable import FileTransfer
import Foundation
import OSLog
import Testing
@testable import TransferFeature

@MainActor
struct OutgoingSendsTests {
    private final class History: TransferHistoryGate, @unchecked Sendable {
        private(set) var records: [TransferRecord] = []
        func add(_ record: TransferRecord) { records.append(record) }
        func delete(_ id: UUID) { records.removeAll { $0.id == id } }
    }

    private final class Cache: AttachmentCacheGate, @unchecked Sendable {
        func cache(_ urls: [URL], names: [String?], forRecord id: UUID) async -> [URL] { urls }
        func fileBytes(for urls: [URL]) -> Int64 { 0 }
        func delete(recordID id: UUID) {}
    }

    private final class Haptics: HapticsGate {
        func light() {}
        func heavy() {}
        func success() {}
        func warning() {}
    }

    /// One item per send, finished by the test.
    private final class Transport {
        var completions: [String: OutgoingBatchSender.ItemCompletion] = [:]
        var progresses: [String: Progress] = [:]
    }

    private let fox = Peer(displayName: "🦊 Fox", deviceID: UUID())
    private let owl = Peer(displayName: "🦉 Owl", deviceID: UUID())
    private let history = History()
    private let transport = Transport()
    private let log = Logger(subsystem: "tests", category: "OutgoingSends")

    private func makeSends() -> OutgoingSends { OutgoingSends(history: history, attachmentCache: Cache(), haptics: Haptics()) }

    private func start(
        _ title: String, to peer: Peer, in sends: OutgoingSends,
        makeRecord: (@MainActor () async -> Void)? = nil
    ) {
        let id = UUID()
        sends.start(title, to: [peer], itemsPerPeer: 1, recordID: id, log: log, makeRecord: {
            await makeRecord?()
            return TransferRecord(id: id, peers: [peer], direction: .sent, type: .file, detail: title)
        }, send: { [transport] _, onItem in
            let progress = Progress(totalUnitCount: 100)
            transport.completions[title] = onItem
            transport.progresses[title] = progress
            return [progress]
        })
    }

    private func finish(_ title: String, _ result: Result<Void, TransferSendError>) throws {
        let completion = try #require(transport.completions[title])
        completion(result)
    }

    private func waitUntil(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<250 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return condition()
    }

    @Test func aSecondSendLeavesTheFirstAlone() async throws {
        let sends = makeSends()
        start("film", to: fox, in: sends)
        start("notes", to: owl, in: sends)
        #expect(sends.all.compactMap(\.title) == ["film", "notes"])

        try finish("notes", .success(()))
        #expect(sends.all.map { $0.transfer?.isComplete } == [false, true])
        #expect(await waitUntil { sends.all.count == 1 }, "a finished one leaves by itself")
        #expect(sends.all.first?.title == "film")
        #expect(history.records.compactMap(\.detail).sorted() == ["film", "notes"])
    }

    @Test func cancellingOneKeepsTheOthers() async throws {
        let sends = makeSends()
        start("film", to: fox, in: sends)
        start("notes", to: owl, in: sends)
        #expect(await waitUntil { history.records.count == 2 })
        sends.all[0].cancel()
        #expect(sends.all.compactMap(\.title) == ["notes"])
        #expect(transport.progresses["film"]?.isCancelled == true)
        #expect(transport.progresses["notes"]?.isCancelled == false)
        #expect(history.records.compactMap(\.detail) == ["notes"])
    }

    @Test func aFailedOneStaysUntilItIsClosed() throws {
        let sends = makeSends()
        var ends: [SendOutcome] = []
        sends.onEnd = { outcome, _ in ends.append(outcome) }
        start("film", to: fox, in: sends)
        start("notes", to: owl, in: sends)
        try finish("film", .failure(.peerUnreachable))
        #expect(ends == [.failed])
        #expect(sends.all.count == 2)
        sends.all[0].dismiss()
        #expect(sends.all.compactMap(\.title) == ["notes"])
    }

    /// Copying large attachments for the history can take longer than sending.
    @Test func aSendThatIsDoneBeforeItsRecordStillGetsOne() async throws {
        let sends = makeSends()
        let (gate, open) = AsyncStream<Void>.makeStream()
        start("film", to: fox, in: sends) { for await _ in gate { return } }
        try finish("film", .success(()))
        #expect(await waitUntil { sends.all.isEmpty })
        #expect(history.records.isEmpty)
        open.yield()
        #expect(await waitUntil { history.records.count == 1 })
    }

    @Test func onlyDevicesOfAMovingSendAreBusy() async throws {
        let sends = makeSends()
        start("film", to: fox, in: sends)
        #expect(sends.isAnyMoving(to: fox) && !sends.isAnyMoving(to: owl))
        let film = try #require(transport.progresses["film"])
        film.pause()
        #expect(await waitUntil { !sends.isAnyMoving(to: fox) })
        #expect(sends.isAnyUnfinished)
    }

    @Test func nothingLeftToResumeShowsNothing() {
        let sends = makeSends()
        sends.resume(to: fox, log: log) { _, _ in [] }
        #expect(sends.all.isEmpty)
    }

    // MARK: - One line for all

    private func status(
        items: Int = 1, bytes: Double = 1, progress: Double = 0, done: Bool = false, failed: Int = 0, paused: Bool = false
    ) -> SendingTransferStatus {
        SendingTransferStatus(
            id: UUID(), totalItems: items, peerCount: 1, isComplete: done, progress: progress, totalBytes: bytes,
            failedItems: failed, isPaused: paused)
    }

    @Test func theSummaryWeighsBySizeAndLeavesOutWhatIsSent() {
        #expect(SendsSummary([]) == nil)
        #expect(SendsSummary([
            status(items: 1, bytes: 900, progress: 0.5), status(items: 5, bytes: 100, progress: 1), status(items: 9, progress: 1, done: true),
        ]) == .sending(items: 6, progress: 0.55))
        #expect(SendsSummary([status(bytes: 0, progress: 0.25), status(bytes: 0, progress: 0.75)]) == .sending(items: 2, progress: 0.5))
        #expect(SendsSummary([status(done: true)]) == .sent)
    }

    @Test func theSummarySaysWhatNeedsTheUserFirst() {
        let paused = status(progress: 0.5, paused: true)
        #expect(SendsSummary([paused, status(done: true)]) == .paused(progress: 0.5))
        #expect(SendsSummary([paused, status(progress: 0.5)]) == .sending(items: 2, progress: 0.5))
        #expect(SendsSummary([status(), status(items: 3, done: true, failed: 2)]) == .failed(items: 2))
    }
}
