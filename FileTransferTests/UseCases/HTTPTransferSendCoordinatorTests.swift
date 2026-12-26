@testable import CoreUtilities
@testable import DataExchange
@testable import Domain
@testable import FileTransfer
import Foundation
@testable import Storage
import Testing
@testable import TransferFeature

// MARK: - Fakes

@MainActor
private final class FakeUploadGate: FileUploadGate {
    weak var events: (any FileUploadEvents)?
    private(set) var requests: [FileUploadRequest] = []
    private(set) var cancelledPrefixes: [String] = []

    func upload(_ request: FileUploadRequest) -> Progress {
        requests.append(request)
        return Progress(totalUnitCount: request.expectedBytes)
    }

    func cancelUploads(withPrefix transferID: String) {
        cancelledPrefixes.append(transferID)
    }

    func finish(_ itemKey: String, with outcome: FileUploadOutcome) {
        events?.uploadFinished(itemKey: itemKey, outcome: outcome)
    }
}

@MainActor
private final class FakeEndpointResolver: PeerEndpointResolving {
    var endpoint: PeerEndpoint? = PeerEndpoint(host: "10.0.0.9", port: 1234)
    private(set) var invalidated: [UUID] = []

    func start() {}
    func stop() {}
    func cachedEndpoint(for deviceID: UUID) -> PeerEndpoint? { endpoint }
    func resolveEndpoint(for deviceID: UUID) async -> PeerEndpoint? { endpoint }
    func invalidate(deviceID: UUID) { invalidated.append(deviceID) }
}

@MainActor
private final class FakeDirectFallback: DirectBatchSending {
    /// When false, sends return [] — simulating "no connection / peer gone".
    var available = true
    private(set) var mediaCalls: [(files: [MediaFileToSend], transferID: String)] = []
    private(set) var fileCalls: [(files: [FileToSend], transferID: String)] = []
    private(set) var abandoned: [String] = []
    private var pendingCompletions: [@MainActor (Result<Void, TransferSendError>) -> Void] = []

    func sendMedia(_ files: [MediaFileToSend], to peer: Peer, transferID: String, onItemCompleted: @escaping @MainActor (Result<Void, TransferSendError>) -> Void) -> [Progress] {
        guard available else { return [] }
        mediaCalls.append((files, transferID))
        pendingCompletions.append(contentsOf: Array(repeating: onItemCompleted, count: files.count))
        return files.map { _ in Progress(totalUnitCount: 100) }
    }

    func abandonTransfer(_ transferID: String, to peer: Peer) { abandoned.append(transferID) }

    func sendFiles(_ files: [FileToSend], to peer: Peer, transferID: String, onItemCompleted: @escaping @MainActor (Result<Void, TransferSendError>) -> Void) -> [Progress] {
        guard available else { return [] }
        fileCalls.append((files, transferID))
        pendingCompletions.append(contentsOf: Array(repeating: onItemCompleted, count: files.count))
        return files.map { _ in Progress(totalUnitCount: 100) }
    }

    func completeAll(with result: Result<Void, TransferSendError>) {
        let completions = pendingCompletions
        pendingCompletions = []
        for completion in completions { completion(result) }
    }
}

private struct InstantChecksummer: Checksumming {
    func sha256Hex(of fileURL: URL) async throws -> String {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            throw CocoaError(.fileNoSuchFile)
        }
        return String(repeating: "0", count: 64)
    }
}

// MARK: - Helpers

@MainActor
private struct Harness {
    let coordinator: HTTPTransferSendCoordinator
    let uploadGate: FakeUploadGate
    let resolver: FakeEndpointResolver
    let direct: FakeDirectFallback
    let endpoint = PeerEndpoint(host: "10.0.0.9", port: 1234)
    let peer = Peer(displayName: "🦊 Bob", deviceID: UUID())
    let authorizer = UploadTokenAuthorizer()

    init(retryPolicy: TransferRetryPolicy = TransferRetryPolicy(maxAttempts: 2, baseDelay: .milliseconds(1), maxDelay: .milliseconds(4)),
         store: (any UnfinishedSendGate)? = nil, checkEvery: Duration = .seconds(5)) {
        uploadGate = FakeUploadGate()
        resolver = FakeEndpointResolver()
        direct = FakeDirectFallback()
        coordinator = HTTPTransferSendCoordinator(
            uploadGate: uploadGate,
            endpointResolver: resolver,
            directFallback: direct,
            checksummer: InstantChecksummer(),
            retryPolicy: retryPolicy,
            authorizer: authorizer,
            store: store, checkEvery: checkEvery
        )
        authorizer.storeOutboundPass(UploadPass(token: "token", serverKey: "bob's key"), for: peer.deviceID!)
        coordinator.setLocalIdentity(deviceID: UUID(), displayName: "🐱 Alice")
    }

    func makeTempFile(_ name: String, bytes: Int = 64) -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("coord_test_\(UUID().uuidString)_\(name)")
        try? Data(repeating: 7, count: bytes).write(to: url)
        return url
    }

    /// Lets the coordinator's internal checksum/upload Tasks run.
    func settle(iterations: Int = 20) async {
        for _ in 0..<iterations { await Task.yield() }
    }
}

// MARK: - Tests

@MainActor
struct HTTPTransferSendCoordinatorTests {

    @Test func happyPath_allItemsDelivered() async throws {
        let harness = Harness()
        let fileURL = harness.makeTempFile("a.jpg")
        defer { try? FileManager.default.removeItem(at: fileURL) }

        var outcomes: [Result<Void, TransferSendError>] = []
        let files = [MediaFileToSend(url: fileURL, logicalIndex: 0, logicalTotal: 1, kind: .regular, suggestedName: "a")]
        let progresses = harness.coordinator.sendMedia(files, to: harness.peer, endpoint: harness.endpoint) { outcomes.append($0) }

        #expect(progresses.count == 1)
        await harness.settle()
        #expect(harness.uploadGate.requests.count == 1)

        let itemKey = harness.uploadGate.requests[0].itemKey
        harness.uploadGate.finish(itemKey, with: .delivered)
        await harness.settle()

        #expect(outcomes.count == 1)
        #expect((try? outcomes[0].get()) != nil)
        #expect(progresses[0].completedUnitCount == progresses[0].totalUnitCount)
    }

    /// The system keeps trying without a word when the other device is gone.
    @Test func anUploadThatStandsStill_pausesOnceTheConnectionIsOver() async {
        let store = UnfinishedSendStore(folder: .temporaryDirectory.appending(path: UUID().uuidString))
        let harness = Harness(store: store, checkEvery: .milliseconds(2))
        let url = harness.makeTempFile("a.mov")
        defer { try? FileManager.default.removeItem(at: url) }
        var outcomes = 0
        let progress = harness.coordinator.sendFiles(
            [FileToSend(url: url, name: "a.mov", index: 0, total: 1)], to: harness.peer, endpoint: harness.endpoint) { _ in outcomes += 1 }[0]
        for _ in 0..<2000 where harness.uploadGate.requests.isEmpty { try? await Task.sleep(for: .milliseconds(2)) }

        harness.authorizer.revoke(peerDeviceID: harness.peer.deviceID!)
        for _ in 0..<2000 where !progress.isPaused { try? await Task.sleep(for: .milliseconds(2)) }
        #expect(progress.isPaused)
        #expect(harness.uploadGate.requests.count == 1, "nothing to try without the other device")
        #expect(harness.coordinator.isIdle)
        #expect(outcomes == 0)
        progress.cancel()
    }

    @Test func noRoomOnTheOtherDevice_failsRightAway() async {
        let harness = Harness()
        let url = harness.makeTempFile("a.mov")
        defer { try? FileManager.default.removeItem(at: url) }
        var error: TransferSendError?
        _ = harness.coordinator.sendFiles(
            [FileToSend(url: url, name: "a.mov", index: 0, total: 1)], to: harness.peer, endpoint: harness.endpoint) {
            if case .failure(let failure) = $0 { error = failure }
        }
        await harness.settle()
        harness.uploadGate.finish(harness.uploadGate.requests[0].itemKey, with: .rejected(status: 413))
        #expect(error == .serverRejected(status: 413))
        #expect(harness.direct.fileCalls.isEmpty)
    }

    @Test func progress_isWhatTheReceiverHas_notWhatWasHandedToTheSystem() async {
        let harness = Harness()
        let url = harness.makeTempFile("a.jpg", bytes: 100)
        defer { try? FileManager.default.removeItem(at: url) }
        let files = [MediaFileToSend(url: url, logicalIndex: 0, logicalTotal: 1, kind: .regular, suggestedName: "a")]
        let progress = harness.coordinator.sendMedia(files, to: harness.peer, endpoint: harness.endpoint) { _ in }[0]
        await harness.settle()
        let itemKey = harness.uploadGate.requests[0].itemKey

        harness.coordinator.peerReceived(30, ofItem: itemKey, from: harness.peer)
        harness.coordinator.uploadProgressed(itemKey: itemKey, sentBytes: 100, totalBytes: 100)
        #expect(progress.completedUnitCount == 30)
        // Nobody else gets a say.
        harness.coordinator.peerReceived(90, ofItem: itemKey, from: Peer(displayName: "🐻 Bear", deviceID: UUID()))
        #expect(progress.completedUnitCount == 30)
        harness.uploadGate.finish(itemKey, with: .delivered)
        #expect(progress.fractionCompleted == 1)
    }

    @Test func headers_carrySameTransferIDAcrossBatchItems() async throws {
        let harness = Harness()
        let urls = [harness.makeTempFile("a.jpg"), harness.makeTempFile("b.jpg")]
        defer { urls.forEach { try? FileManager.default.removeItem(at: $0) } }

        let files = urls.enumerated().map { idx, url in
            MediaFileToSend(url: url, logicalIndex: idx, logicalTotal: 2, kind: .regular, suggestedName: nil)
        }
        _ = harness.coordinator.sendMedia(files, to: harness.peer, endpoint: harness.endpoint) { _ in }
        await harness.settle()

        let ids = Set(harness.uploadGate.requests.compactMap { $0.headers[TransferHTTPHeaders.transferID] })
        #expect(harness.uploadGate.requests.count == 2)
        #expect(ids.count == 1)
    }

    @Test func transportFailure_retriesThenFallsBackToDirect_withSameTransferID() async throws {
        let harness = Harness()
        let fileURL = harness.makeTempFile("doc.pdf")
        defer { try? FileManager.default.removeItem(at: fileURL) }

        var outcomes: [Result<Void, TransferSendError>] = []
        let files = [FileToSend(url: fileURL, name: "doc.pdf", index: 0, total: 1)]
        _ = harness.coordinator.sendFiles(files, to: harness.peer, endpoint: harness.endpoint) { outcomes.append($0) }
        await harness.settle()
        #expect(harness.uploadGate.requests.count == 1)
        let transferID = harness.uploadGate.requests[0].headers[TransferHTTPHeaders.transferID]!

        // Attempt 1 fails → retry scheduled (1ms backoff).
        harness.uploadGate.finish(harness.uploadGate.requests[0].itemKey, with: .transport("refused"))
        try await Task.sleep(for: .milliseconds(50))
        await harness.settle()
        #expect(harness.uploadGate.requests.count == 2, "second attempt expected after backoff")

        // Attempt 2 fails → maxAttempts (2) exhausted → direct fallback.
        harness.uploadGate.finish(harness.uploadGate.requests[1].itemKey, with: .transport("refused"))
        await harness.settle()

        #expect(harness.direct.fileCalls.count == 1)
        #expect(harness.direct.fileCalls[0].transferID == transferID, "fallback must preserve the batch transferID")
        #expect(outcomes.isEmpty, "items handed to the connection are not terminal yet")

        harness.direct.completeAll(with: .success(()))
        #expect(outcomes.count == 1)
        #expect((try? outcomes[0].get()) != nil)
    }

    @Test func non422ClientRejection_fallsBackImmediately() async throws {
        let harness = Harness()
        let fileURL = harness.makeTempFile("x.heic")
        defer { try? FileManager.default.removeItem(at: fileURL) }

        let files = [MediaFileToSend(url: fileURL, logicalIndex: 0, logicalTotal: 1, kind: .regular, suggestedName: nil)]
        _ = harness.coordinator.sendMedia(files, to: harness.peer, endpoint: harness.endpoint) { _ in }
        await harness.settle()

        harness.uploadGate.finish(harness.uploadGate.requests[0].itemKey, with: .rejected(status: 400))
        await harness.settle()

        #expect(harness.uploadGate.requests.count == 1, "400 must not be retried over HTTP")
        #expect(harness.direct.mediaCalls.count == 1)
    }

    @Test func directUnavailable_reportsHonestFailure() async throws {
        let harness = Harness()
        let fileURL = harness.makeTempFile("y.mov")
        defer { try? FileManager.default.removeItem(at: fileURL) }
        harness.direct.available = false

        var outcomes: [Result<Void, TransferSendError>] = []
        let files = [MediaFileToSend(url: fileURL, logicalIndex: 0, logicalTotal: 1, kind: .regular, suggestedName: nil)]
        _ = harness.coordinator.sendMedia(files, to: harness.peer, endpoint: harness.endpoint) { outcomes.append($0) }
        await harness.settle()

        harness.uploadGate.finish(harness.uploadGate.requests[0].itemKey, with: .rejected(status: 404))
        await harness.settle()

        #expect(outcomes.count == 1)
        if case .failure(let error) = outcomes[0] {
            #expect(error == .peerUnreachable)
        } else {
            Issue.record("expected failure when both transports are unavailable")
        }
    }

    @Test func missingSourceFile_failsThatItemOnly() async throws {
        let harness = Harness()
        let goodURL = harness.makeTempFile("good.jpg")
        defer { try? FileManager.default.removeItem(at: goodURL) }
        let missingURL = FileManager.default.temporaryDirectory.appendingPathComponent("missing_\(UUID().uuidString).jpg")

        var outcomes: [Result<Void, TransferSendError>] = []
        let files = [
            MediaFileToSend(url: goodURL, logicalIndex: 0, logicalTotal: 2, kind: .regular, suggestedName: nil),
            MediaFileToSend(url: missingURL, logicalIndex: 1, logicalTotal: 2, kind: .regular, suggestedName: nil),
        ]
        _ = harness.coordinator.sendMedia(files, to: harness.peer, endpoint: harness.endpoint) { outcomes.append($0) }
        await harness.settle()

        #expect(harness.uploadGate.requests.count == 1, "only the existing file should upload")
        #expect(outcomes.count == 1)
        if case .failure(let error) = outcomes.first {
            #expect(error == .sourceFileMissing)
        } else {
            Issue.record("expected sourceFileMissing failure")
        }

        harness.uploadGate.finish(harness.uploadGate.requests[0].itemKey, with: .delivered)
        await harness.settle()
        #expect(outcomes.count == 2)
    }

    @Test func fallback_cancelsRemainingHTTPUploads() async throws {
        let harness = Harness(retryPolicy: TransferRetryPolicy(maxAttempts: 1))
        let urls = [harness.makeTempFile("a.jpg"), harness.makeTempFile("b.jpg")]
        defer { urls.forEach { try? FileManager.default.removeItem(at: $0) } }

        var outcomes: [Result<Void, TransferSendError>] = []
        let files = urls.enumerated().map { idx, url in
            MediaFileToSend(url: url, logicalIndex: idx, logicalTotal: 2, kind: .regular, suggestedName: nil)
        }
        _ = harness.coordinator.sendMedia(files, to: harness.peer, endpoint: harness.endpoint) { outcomes.append($0) }
        await harness.settle()
        #expect(harness.uploadGate.requests.count == 2)
        let transferID = harness.uploadGate.requests[0].headers[TransferHTTPHeaders.transferID]!

        // First item fails terminally (maxAttempts 1) → batch falls back;
        // the second item's in-flight upload must be cancelled and re-sent via the connection.
        harness.uploadGate.finish(harness.uploadGate.requests[0].itemKey, with: .transport("reset"))
        await harness.settle()

        #expect(harness.uploadGate.cancelledPrefixes == [transferID])
        #expect(harness.direct.mediaCalls.count == 1)
        #expect(harness.direct.mediaCalls[0].files.count == 2, "both undelivered items go to the connection")

        // The cancelled task's outcome must not double-drive the state machine.
        harness.uploadGate.finish(harness.uploadGate.requests[1].itemKey, with: .cancelled)
        await harness.settle()
        #expect(outcomes.isEmpty)

        harness.direct.completeAll(with: .success(()))
        #expect(outcomes.count == 2)
    }

    // MARK: - Cancel

    @Test func cancellingProgress_stopsTheUploadAndFailsTheItemOnce() async throws {
        let harness = Harness()
        let urls = [harness.makeTempFile("a.jpg"), harness.makeTempFile("b.jpg")]
        defer { urls.forEach { try? FileManager.default.removeItem(at: $0) } }

        var outcomes: [Result<Void, TransferSendError>] = []
        let files = urls.enumerated().map { idx, url in
            MediaFileToSend(url: url, logicalIndex: idx, logicalTotal: 2, kind: .regular, suggestedName: nil)
        }
        let progresses = harness.coordinator.sendMedia(files, to: harness.peer, endpoint: harness.endpoint) { outcomes.append($0) }
        await harness.settle()
        let firstKey = harness.uploadGate.requests[0].itemKey

        progresses[0].cancel()
        await harness.settle()

        #expect(harness.uploadGate.cancelledPrefixes == [firstKey], "only the cancelled item's upload stops")
        #expect(outcomes.count == 1)
        if case .failure(.cancelled) = outcomes.first {} else { Issue.record("expected .cancelled, got \(outcomes)") }

        // The upload's own .cancelled outcome must not start a retry.
        harness.uploadGate.finish(firstKey, with: .cancelled)
        await harness.settle()
        #expect(harness.uploadGate.requests.count == 2, "no retry of the cancelled item")
        #expect(outcomes.count == 1)
        #expect(harness.direct.abandoned.isEmpty, "the batch hasn't ended yet")
    }

    @Test func batchEndingWithAFailure_tellsTheReceiverToDropIt() async throws {
        let harness = Harness()
        let urls = [harness.makeTempFile("a.jpg"), harness.makeTempFile("b.jpg")]
        defer { urls.forEach { try? FileManager.default.removeItem(at: $0) } }

        let files = urls.enumerated().map { idx, url in
            MediaFileToSend(url: url, logicalIndex: idx, logicalTotal: 2, kind: .regular, suggestedName: nil)
        }
        let progresses = harness.coordinator.sendMedia(files, to: harness.peer, endpoint: harness.endpoint) { _ in }
        await harness.settle()
        let transferID = harness.uploadGate.requests[0].headers[TransferHTTPHeaders.transferID]!

        harness.uploadGate.finish(harness.uploadGate.requests[1].itemKey, with: .delivered)
        progresses[0].cancel()
        await harness.settle()

        #expect(harness.direct.abandoned == [transferID])
        #expect(harness.coordinator.isIdle)
    }

    @Test func batchDeliveredInFull_isNotAbandoned() async throws {
        let harness = Harness()
        let url = harness.makeTempFile("a.jpg")
        defer { try? FileManager.default.removeItem(at: url) }

        let files = [MediaFileToSend(url: url, logicalIndex: 0, logicalTotal: 1, kind: .regular, suggestedName: nil)]
        _ = harness.coordinator.sendMedia(files, to: harness.peer, endpoint: harness.endpoint) { _ in }
        await harness.settle()
        harness.uploadGate.finish(harness.uploadGate.requests[0].itemKey, with: .delivered)
        await harness.settle()

        #expect(harness.direct.abandoned.isEmpty)
    }
}
