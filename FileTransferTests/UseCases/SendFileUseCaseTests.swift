@testable import CoreSystemInterfaces
@testable import Domain
@testable import FileTransfer
import Foundation
import Testing
@testable import TransferFeature

// MARK: - Spies

@MainActor
private final class SpyNearbySessionService: NearbySessionService {
    var delegate: (any NearbySessionServiceDelegate)?
    private(set) var sendFilesCalls: [(files: [FileToSend], peer: Peer)] = []

    func start(displayName: String) {}
    func stop() {}
    func connect(to peer: Peer, isReconnect: Bool) {}
    func disconnect(from peer: Peer) {}
    func send(text: String, to peer: Peer) {}
    @discardableResult
    func sendMedia(_ files: [MediaFileToSend], to peer: Peer, onItemCompleted: @escaping @MainActor (Result<Void, TransferSendError>) -> Void) -> [Progress] { [] }
    @discardableResult
    func sendFiles(_ files: [FileToSend], to peer: Peer, onItemCompleted: @escaping @MainActor (Result<Void, TransferSendError>) -> Void) -> [Progress] {
        sendFilesCalls.append((files, peer))
        return []
    }
    func sendContact(data: Data, to peer: Peer) {}
    func sendPing(to peer: Peer) {}
    func sendPong(to peer: Peer) {}
    func acceptInvitation(from peer: Peer) {}
    func declineInvitation(from peer: Peer) {}
    func forget(_ peer: Peer) {}
}

private final class SpyHistoryGate: TransferHistoryGate, @unchecked Sendable {
    private(set) var addedRecords: [TransferRecord] = []
    func add(_ record: TransferRecord) { addedRecords.append(record) }
    func delete(_ id: UUID) { addedRecords.removeAll { $0.id == id } }
}

private final class SpyAttachmentCache: AttachmentCacheGate, @unchecked Sendable {
    private(set) var cacheCallCount = 0
    func cache(_ urls: [URL], names: [String?], forRecord id: UUID) async -> [URL] {
        cacheCallCount += 1
        return urls
    }
    func fileBytes(for urls: [URL]) -> Int64 { 0 }
    func delete(recordID id: UUID) {}
}

@MainActor
private final class SpyHapticsGate: HapticsGate {
    private(set) var heavyCallCount = 0
    func light() {}
    func heavy() { heavyCallCount += 1 }
    func success() {}
    func warning() {}
}

// MARK: - Tests

@MainActor
struct SendFileUseCaseTests {

    private func peer(_ name: String) -> Peer { Peer(displayName: name, deviceID: UUID()) }

    private func makeUseCase() -> (SendFileUseCase, SpyNearbySessionService, SpyHistoryGate, SpyAttachmentCache) {
        let service = SpyNearbySessionService()
        let history = SpyHistoryGate()
        let cache = SpyAttachmentCache()
        let useCase = SendFileUseCase(
            session: service, sends: OutgoingSends(history: history, attachmentCache: cache, haptics: SpyHapticsGate()),
            attachmentCache: cache)
        return (useCase, service, history, cache)
    }

    /// Until the history has the send. Counts polls, see AGENTS.md.
    private func recorded(_ history: SpyHistoryGate) async {
        for _ in 0..<500 where history.addedRecords.isEmpty { try? await Task.sleep(for: .milliseconds(10)) }
    }

    @Test func send_multiplePeers_createsSingleRecordWithAllPeers() async throws {
        let (useCase, service, history, cache) = makeUseCase()
        let peers = [peer("🐟 Fish"), peer("🦊 Fox")]

        useCase.send([URL(fileURLWithPath: "/tmp/report.pdf")], to: peers)
        await recorded(history)

        #expect(history.addedRecords.count == 1, "one send to multiple peers must produce a single history entry")
        #expect(history.addedRecords.first?.peers.count == 2)
        #expect(service.sendFilesCalls.count == 2, "the file must still be sent to every peer individually")
        #expect(cache.cacheCallCount == 1, "attachments are cached once, not once per peer")
    }

    @Test func send_singlePeer_createsRecordWithThatPeer() async throws {
        let (useCase, _, history, _) = makeUseCase()
        let p = peer("🐟 Fish")

        useCase.send([URL(fileURLWithPath: "/tmp/report.pdf")], to: [p])
        await recorded(history)

        #expect(history.addedRecords.count == 1)
        #expect(history.addedRecords.first?.peers == [p])
    }

    @Test func send_aFolder_isMarkedAsOne() async throws {
        let (useCase, service, history, _) = makeUseCase()
        let folder = URL.temporaryDirectory.appending(path: "fp_\(UUID().uuidString)_Trip")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        useCase.send([folder, URL(fileURLWithPath: "/tmp/report.pdf")], to: [peer("🐟 Fish")])
        await recorded(history)

        let files = try #require(service.sendFilesCalls.first?.files)
        #expect(files.map(\.name) == ["Trip", "report.pdf"] && files.map(\.isFolder) == [true, false])
        #expect(history.addedRecords.first?.detail == "2 items")
    }

    @Test func send_noPeers_addsNoRecord() async throws {
        let (useCase, _, history, _) = makeUseCase()

        useCase.send([URL(fileURLWithPath: "/tmp/report.pdf")], to: [])
        try await Task.sleep(for: .milliseconds(50))

        #expect(history.addedRecords.isEmpty)
    }

    @Test func send_noFiles_addsNoRecord() async throws {
        let (useCase, _, history, _) = makeUseCase()

        useCase.send([], to: [peer("🐟 Fish")])
        try await Task.sleep(for: .milliseconds(50))

        #expect(history.addedRecords.isEmpty)
    }
}
