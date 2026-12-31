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
private final class FakeLink: PeerTransferLink {
    var plainUploadPort: UInt16?
    let gate = FakeUploadGate()
    var uploads: any FileUploadGate { gate }
    var onUpload: (@MainActor (any UploadConnection) -> Void)?
    private(set) var abandoned: [String] = []
    func abandonTransfer(_ transferID: String, to peer: Peer) { abandoned.append(transferID) }
    func reportReceived(_ bytes: Int64, ofItem itemKey: String, to peer: Peer) {}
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
    let direct: FakeLink
    let endpoint = PeerEndpoint(host: "10.0.0.9", port: 1234)
    let peer = Peer(displayName: "🦊 Bob", deviceID: UUID())
    let authorizer = UploadTokenAuthorizer()

    init(retryPolicy: TransferRetryPolicy = TransferRetryPolicy(maxAttempts: 2, baseDelay: .milliseconds(1), maxDelay: .milliseconds(4)),
         store: (any UnfinishedSendGate)? = nil, checkEvery: Duration = .seconds(5)) {
        uploadGate = FakeUploadGate()
        resolver = FakeEndpointResolver()
        direct = FakeLink()
        coordinator = HTTPTransferSendCoordinator(
            uploadGate: uploadGate,
            endpointResolver: resolver,
            link: direct,
            checksummer: InstantChecksummer(),
            retryPolicy: retryPolicy,
            authorizer: authorizer,
            store: store, checkEvery: checkEvery
        )
        authorizer.storeOutboundPass(UploadPass(token: "token", serverKey: "bob's key"), for: peer.deviceID!)
        coordinator.setLocalIdentity(deviceID: UUID())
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

    /// After a reconnect the new pass arrives a moment later than the connection.
    /// What was asked in between carries the old one, and is refused.
    @Test func aRefusalOfTheOldPass_isAskedAgainWithTheNewOne() async throws {
        let harness = Harness()
        harness.resolver.endpoint = nil
        let fileURL = harness.makeTempFile("a.jpg")
        defer { try? FileManager.default.removeItem(at: fileURL) }
        var outcomes: [Result<Void, TransferSendError>] = []
        let files = [MediaFileToSend(url: fileURL, logicalIndex: 0, logicalTotal: 1, kind: .regular, suggestedName: "a")]
        _ = harness.coordinator.sendMedia(files, to: harness.peer, endpoint: nil) { outcomes.append($0) }
        await harness.settle()
        let gate = harness.direct.gate
        try #require(gate.requests.count == 1)

        harness.authorizer.storeOutboundPass(UploadPass(token: "new token", serverKey: "bob's key"), for: harness.peer.deviceID!)
        gate.finish(gate.requests[0].itemKey, with: .rejected(status: 403))
        await harness.settle()
        #expect(outcomes.isEmpty)
        try #require(gate.requests.count == 2)
        #expect(gate.requests[1].headers[TransferHTTPHeaders.auth] == "new token")

        // The new one was refused as well, so there's nothing left to try.
        gate.finish(gate.requests[1].itemKey, with: .rejected(status: 403))
        await harness.settle()
        #expect(gate.requests.count == 2)
        #expect(outcomes.count == 1)
        #expect(throws: TransferSendError.self) { try outcomes.first?.get() }
    }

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

    /// It may still be on the network the other device just left.
    @Test func anUploadThatStandsStillAfterAReconnect_startsOverSoon() async {
        let harness = Harness(checkEvery: .seconds(3600))
        let url = harness.makeTempFile("a.mov")
        defer { try? FileManager.default.removeItem(at: url) }
        _ = harness.coordinator.sendFiles(
            [FileToSend(url: url, name: "a.mov", index: 0, total: 1)], to: harness.peer, endpoint: harness.endpoint) { _ in }
        await harness.settle()
        let quick = HTTPTransferSendCoordinator.quietChecksAllowedUnproven + 1
        for _ in 0..<quick { harness.coordinator.checkForStandstill() }
        for _ in 0..<50 { try? await Task.sleep(for: .milliseconds(1)) }
        #expect(harness.uploadGate.requests.count == 1, "nothing happened to the connection")

        harness.coordinator.peerReady(harness.peer)
        for _ in 0..<quick { harness.coordinator.checkForStandstill() }
        for _ in 0..<2000 where harness.uploadGate.requests.count < 2 { try? await Task.sleep(for: .milliseconds(2)) }
        #expect(harness.uploadGate.requests.count == 2)

        // Once something moves, it's as patient as before.
        harness.coordinator.peerReady(harness.peer)
        let request = harness.uploadGate.requests[1]
        harness.coordinator.uploadProgressed(itemKey: request.itemKey, sentBytes: 1, totalBytes: request.expectedBytes)
        for _ in 0..<quick { harness.coordinator.checkForStandstill() }
        for _ in 0..<50 { try? await Task.sleep(for: .milliseconds(1)) }
        #expect(harness.uploadGate.requests.count == 2)
    }

    @Test func aPausedUploadThatStandsStillAfterAReconnect_startsOverSoon() async {
        let store = UnfinishedSendStore(folder: .temporaryDirectory.appending(path: UUID().uuidString))
        let harness = Harness(store: store, checkEvery: .seconds(3600))
        let url = harness.makeTempFile("a.mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let progress = harness.coordinator.sendFiles(
            [FileToSend(url: url, name: "a.mov", index: 0, total: 1)], to: harness.peer, endpoint: harness.endpoint) { _ in }[0]
        func uploads(_ count: Int) async -> Bool {
            for _ in 0..<2000 where harness.uploadGate.requests.count < count { try? await Task.sleep(for: .milliseconds(2)) }
            return harness.uploadGate.requests.count == count
        }
        #expect(await uploads(1))
        harness.coordinator.hold(harness.peer)
        #expect(progress.isPaused)
        harness.coordinator.peerReady(harness.peer)
        #expect(await uploads(2))

        for _ in 0...HTTPTransferSendCoordinator.quietChecksAllowedUnproven { harness.coordinator.checkForStandstill() }
        #expect(await uploads(3))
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
        #expect(harness.direct.gate.requests.isEmpty)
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

    @Test func transportFailure_retriesThenUsesTheConnection_withSameTransferID() async throws {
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

        // Attempt 2 fails → maxAttempts (2) exhausted → over the connection.
        harness.uploadGate.finish(harness.uploadGate.requests[1].itemKey, with: .transport("refused"))
        await harness.settle()

        let request = try #require(harness.direct.gate.requests.first)
        #expect(harness.direct.gate.requests.count == 1 && request.endpoint == nil)
        #expect(request.headers[TransferHTTPHeaders.transferID] == transferID, "it's still the same batch")
        #expect(outcomes.isEmpty, "not over yet")

        harness.direct.gate.finish(request.itemKey, with: .delivered)
        #expect(outcomes.count == 1)
        #expect((try? outcomes[0].get()) != nil)
    }

    @Test func non422ClientRejection_usesTheConnectionImmediately() async throws {
        let harness = Harness()
        let fileURL = harness.makeTempFile("x.heic")
        defer { try? FileManager.default.removeItem(at: fileURL) }

        let files = [MediaFileToSend(url: fileURL, logicalIndex: 0, logicalTotal: 1, kind: .regular, suggestedName: nil)]
        _ = harness.coordinator.sendMedia(files, to: harness.peer, endpoint: harness.endpoint) { _ in }
        await harness.settle()

        harness.uploadGate.finish(harness.uploadGate.requests[0].itemKey, with: .rejected(status: 400))
        await harness.settle()

        #expect(harness.uploadGate.requests.count == 1, "400 must not be retried over HTTP")
        #expect(harness.direct.gate.requests.count == 1)
    }

    @Test func refusedBothWays_reportsHonestFailure() async throws {
        let harness = Harness()
        let fileURL = harness.makeTempFile("y.mov")
        defer { try? FileManager.default.removeItem(at: fileURL) }

        var outcomes: [Result<Void, TransferSendError>] = []
        let files = [MediaFileToSend(url: fileURL, logicalIndex: 0, logicalTotal: 1, kind: .regular, suggestedName: nil)]
        _ = harness.coordinator.sendMedia(files, to: harness.peer, endpoint: harness.endpoint) { outcomes.append($0) }
        await harness.settle()

        harness.uploadGate.finish(harness.uploadGate.requests[0].itemKey, with: .rejected(status: 404))
        await harness.settle()
        harness.direct.gate.finish(harness.uploadGate.requests[0].itemKey, with: .rejected(status: 400))
        await harness.settle()

        #expect(outcomes.count == 1)
        if case .failure(let error) = outcomes[0] {
            #expect(error == .serverRejected(status: 400))
        } else {
            Issue.record("expected failure when neither way works")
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

    @Test func changingTheWay_takesTheWholeBatch() async throws {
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

        // First item fails terminally (maxAttempts 1) → the batch changes its way;
        // the second item's in-flight upload must be cancelled and re-sent via the connection.
        harness.uploadGate.finish(harness.uploadGate.requests[0].itemKey, with: .transport("reset"))
        await harness.settle()

        #expect(harness.uploadGate.cancelledPrefixes == [harness.uploadGate.requests[1].itemKey])
        #expect(harness.direct.gate.requests.count == 2, "both undelivered items go over the connection")

        // The cancelled task's outcome must not double-drive the state machine.
        harness.uploadGate.finish(harness.uploadGate.requests[1].itemKey, with: .cancelled)
        await harness.settle()
        #expect(outcomes.isEmpty)

        for request in harness.direct.gate.requests { harness.direct.gate.finish(request.itemKey, with: .delivered) }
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

        // Which one is ready first isn't certain.
        harness.uploadGate.finish("\(transferID)/1/regular", with: .delivered)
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
