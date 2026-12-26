@testable import CoreNetworking
@testable import CoreSystemInterfaces
import CryptoKit
@testable import DataExchange
@testable import Domain
@testable import FileTransfer
import Foundation
import Network
@testable import Storage
import Testing
@testable import TransferFeature

/// Two complete transfer stacks over loopback, whose connection is cut or which
/// are started anew while a file is on its way.
@MainActor
@Suite(.serialized)
struct ResumableTransferTests {

    /// Knows where the other device's server is, as Bonjour would.
    private final class FixedResolver: PeerEndpointResolving {
        var endpoint: PeerEndpoint?
        func start() {}
        func stop() {}
        func cachedEndpoint(for deviceID: UUID) -> PeerEndpoint? { endpoint }
        func resolveEndpoint(for deviceID: UUID) async -> PeerEndpoint? { endpoint }
        func invalidate(deviceID: UUID) {}
    }

    /// Survives a restart of the app, unlike `Device`.
    private struct Identity {
        let peer: Peer
        let certificate: DeviceCertificate
        let folder = URL.temporaryDirectory.appending(path: "resume_\(UUID().uuidString)")
        init(_ name: String) {
            certificate = DeviceCertificate(key: P256.Signing.PrivateKey(), name: "Test")!
            peer = Peer(displayName: name, deviceID: certificate.deviceID)
        }
    }

    /// Real uploads, but the sender never hears that they were received, as when
    /// the Wi-Fi swallows the answer.
    private final class DeafUploads: FileUploadGate, FileUploadEvents {
        private let real = BackgroundURLSessionUploadClient(configuration: .ephemeral)
        weak var events: (any FileUploadEvents)?
        private(set) var unheard = 0
        init() { real.events = self }

        func upload(_ request: FileUploadRequest) -> Progress { real.upload(request) }
        func cancelUploads(withPrefix transferID: String) { real.cancelUploads(withPrefix: transferID) }
        func missingBytes(of request: FileUploadRequest) async -> MissingBytesAnswer { await real.missingBytes(of: request) }
        func uploadProgressed(itemKey: String, sentBytes: Int64, totalBytes: Int64) {
            events?.uploadProgressed(itemKey: itemKey, sentBytes: sentBytes, totalBytes: totalBytes)
        }
        func uploadFinished(itemKey: String, outcome: FileUploadOutcome) {
            if outcome == .delivered { unheard += 1 } else { events?.uploadFinished(itemKey: itemKey, outcome: outcome) }
        }
        func wokenForUploads() {}
    }

    /// Real uploads that the system can end, as it does when the user swipes the
    /// app away: it cancels them, and the app may still hear of that.
    private final class EndableUploads: FileUploadGate {
        private let real = BackgroundURLSessionUploadClient(configuration: .ephemeral)
        private var keys: Set<String> = []
        var events: (any FileUploadEvents)? { get { real.events } set { real.events = newValue } }

        func upload(_ request: FileUploadRequest) -> Progress {
            keys.insert(request.itemKey)
            return real.upload(request)
        }
        func cancelUploads(withPrefix transferID: String) { real.cancelUploads(withPrefix: transferID) }
        func missingBytes(of request: FileUploadRequest) async -> MissingBytesAnswer { await real.missingBytes(of: request) }
        func endBySystem() {
            for key in keys { events?.uploadFinished(itemKey: key, outcome: .cancelled) }
            real.cancelUploads(withPrefix: "")
        }
    }

    private final class Background: BackgroundTimeGate {
        var hasActiveWork = false
        var progress: @MainActor () -> (done: Int64, total: Int64) = { (0, 0) }
        var isDone: @MainActor () -> Bool = { true }
        var onSystemDisplay: (@MainActor (Bool) -> Void)?
        func renew() {}
    }

    private final class Device: NearbySessionServiceDelegate {
        private static var known: [UUID] = []
        let identity: Identity
        let tokens = UploadTokenAuthorizer()
        let resolver = FixedResolver()
        let direct: NetworkNearbyService
        let server: HTTPFileTransferServer
        let service: HybridNearbyService
        let background = Background()
        var isConnected = false
        var received: [String: URL] = [:]
        var started = 0
        var furthest: Int64 = 0
        var onBytes: ((Int64) -> Void)?
        var unfinishedFound = false
        var abandoned = 0

        init(_ identity: Identity, uploads: any FileUploadGate = BackgroundURLSessionUploadClient(configuration: .ephemeral)) {
            self.identity = identity
            direct = NetworkNearbyService(certificate: identity.certificate, knownDevices: { Self.known }, uploadAuthorizer: tokens, usesBonjour: false)
            server = HTTPFileTransferServer(
                authorizer: tokens, certificate: identity.certificate,
                store: PartialTransferStore(folder: identity.folder.appending(path: "in")))
            service = HybridNearbyService(
                direct: direct, server: server, endpointResolver: resolver,
                httpSender: HTTPTransferSendCoordinator(
                    uploadGate: uploads,
                    endpointResolver: resolver, directFallback: direct,
                    retryPolicy: TransferRetryPolicy(baseDelay: .milliseconds(50), maxDelay: .milliseconds(200)),
                    authorizer: tokens, store: UnfinishedSendStore(folder: identity.folder.appending(path: "out"))),
                activityGate: nil, uploadAuthorizer: tokens, backgroundKeeper: background,
                certificate: identity.certificate)
            Self.known.append(identity.certificate.deviceID)
            service.delegate = self
            service.start(displayName: identity.peer.displayName)
        }

        /// As when the app is ended: nothing is said, and nothing cleaned up.
        func end() { direct.stop(); server.stop() }

        func didDiscover(peer: Peer) {}
        func didLose(peer: Peer) {}
        func didConnect(peer: Peer) { isConnected = true }
        func didDisconnect(peer: Peer) { isConnected = false }
        func didReceiveInvitation(from peer: Peer) { service.acceptInvitation(from: peer) }
        func didReceive(message: TransferMessage) {}
        func didStartReceivingFile(transferID: String, totalCount: Int, from peer: Peer) { started += 1 }
        func didReceiveFile(transferID: String, index: Int, totalCount: Int, at url: URL, name: String, from peer: Peer) {
            received[name] = url
        }
        func didReceiveBytes(_ bytes: Int64, of size: Int64, ofItem itemKey: String, from peer: Peer) {
            furthest = max(furthest, bytes)
            onBytes?(bytes)
        }
        func didAbandonTransfer(transferID: String, from peer: Peer) { abandoned += 1 }
        func didFindUnfinishedSends(to peer: Peer) { unfinishedFound = true }
    }

    private static func wait(polls: Int = 3000, _ condition: () -> Bool) async -> Bool {
        for _ in 0..<polls {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }

    private func connect(_ fox: Device, to owl: Device) async {
        #expect(await Self.wait { owl.direct.port != nil && (owl.server.port ?? 0) != 0 })
        fox.resolver.endpoint = PeerEndpoint(host: "127.0.0.1", port: owl.server.port ?? 1)
        fox.direct.devicesFound([.init(
            announcement: DeviceAnnouncement(of: owl.identity.peer.deviceID!), name: owl.identity.peer.displayName,
            endpoint: .hostPort(host: "127.0.0.1", port: owl.direct.port ?? 1))])
        fox.service.connect(to: owl.identity.peer, isReconnect: false)
        #expect(await Self.wait {
            fox.isConnected && owl.isConnected && fox.tokens.outboundPass(for: owl.identity.peer.deviceID!) != nil
        })
    }

    /// Different everywhere, so bytes in the wrong place are noticed.
    private func makeFile(_ megabytes: Int, seed: UInt8 = 0) throws -> (url: URL, digest: SHA256.Digest) {
        let url = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).bin")
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let handle = try FileHandle(forWritingTo: url)
        var hasher = SHA256()
        for block in 0..<megabytes {
            var data = Data(count: 1 << 20)
            data.withUnsafeMutableBytes { bytes in
                let words = bytes.bindMemory(to: UInt64.self)
                var value = UInt64(block &* 7919 &+ Int(seed)) &+ 1
                for index in words.indices { value = value &* 6364136223846793005 &+ 1442695040888963407; words[index] = value }
            }
            hasher.update(data: data)
            try handle.write(contentsOf: data)
        }
        try handle.close()
        return (url, hasher.finalize())
    }

    private func digest(of url: URL?) throws -> SHA256.Digest { SHA256.hash(data: try Data(contentsOf: #require(url), options: .alwaysMapped)) }

    private func files(_ url: URL, name: String = "film.mov") -> [FileToSend] { [FileToSend(url: url, name: name, index: 0, total: 1)] }

    /// The receivers have everything, so the sender mustn't stay at "Sending".
    @Test func aLostAnswerDoesntKeepTheSendGoing() async throws {
        let uploads = DeafUploads()
        let owlID = Identity("🦉 Owl")
        let fox = Device(Identity("🦊 Fox"), uploads: uploads), owl = Device(owlID)
        defer { fox.end(); owl.end() }
        await connect(fox, to: owl)
        let items = try (0..<3).map { FileToSend(url: try makeFile(2, seed: UInt8($0)).url, name: "\($0).jpg", index: $0, total: 3) }
        var results: [Result<Void, TransferSendError>] = []
        let progress = fox.service.sendFiles(items, to: owlID.peer) { results.append($0) }
        #expect(await Self.wait { owl.received.count == 3 && uploads.unheard == 3 })
        // Well before the minute after which an upload is started over.
        #expect(await Self.wait(polls: 1000) { results.count == 3 })
        #expect(results.allSatisfy { if case .success = $0 { true } else { false } })
        #expect(progress.allSatisfy { $0.fractionCompleted == 1 } && owl.started == 1)
    }

    @Test func aReceiverThatWasClosedGetsTheRest() async throws {
        let foxID = Identity("🦊 Fox"), owlID = Identity("🦉 Owl")
        let fox = Device(foxID)
        var owl = Device(owlID)
        defer { fox.end(); owl.end() }
        await connect(fox, to: owl)
        let film = try makeFile(300)

        // Closed at about a third.
        owl.onBytes = { [owl] in if $0 > 100 << 20 { owl.end() } }
        var results: [Result<Void, TransferSendError>] = []
        let progress = fox.service.sendFiles(files(film.url), to: owlID.peer) { results.append($0) }[0]
        #expect(await Self.wait { progress.isPaused })
        #expect(results.isEmpty)
        #expect(owl.received.isEmpty)
        #expect(!fox.background.isDone(), "the system mustn't show a check for this")

        owl = Device(owlID)
        await connect(fox, to: owl)
        var first: Int64?
        owl.onBytes = { if first == nil { first = $0 } }
        #expect(await Self.wait { !results.isEmpty })
        #expect(throws: Never.self) { try results.first?.get() }
        #expect(try digest(of: owl.received["film.mov"]) == film.digest)
        #expect(progress.fractionCompleted == 1)
        #expect((first ?? 0) > 90 << 20, "goes on where it was")
        #expect(fox.background.isDone() && owl.background.isDone())
        #expect(owl.started == 1)
    }

    /// 5 GB, stopped twice on the way: once by closing the receiver, once by
    /// losing the connection. Needs 15 GB of free space, so only on demand:
    /// `TEST_RUNNER_FT_LARGE_FILE_MB=5120 xcodebuild test …`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["FT_LARGE_FILE_MB"] != nil))
    func aLargeFileSurvivesTwoInterruptions() async throws {
        let megabytes = Int(ProcessInfo.processInfo.environment["FT_LARGE_FILE_MB"] ?? "") ?? 5120
        let size = Int64(megabytes) << 20
        let foxID = Identity("🦊 Fox"), owlID = Identity("🦉 Owl")
        let fox = Device(foxID)
        var owl = Device(owlID)
        let film = try makeFile(megabytes)
        defer {
            fox.end(); owl.end()
            for url in [film.url, foxID.folder, owlID.folder] + owl.received.values { try? FileManager.default.removeItem(at: url) }
        }
        await connect(fox, to: owl)

        owl.onBytes = { [owl] in if $0 > size / 3 { owl.end() } }
        var results: [Result<Void, TransferSendError>] = []
        let progress = fox.service.sendFiles(files(film.url), to: owlID.peer) { results.append($0) }[0]
        #expect(await Self.wait(polls: 30_000) { progress.isPaused })

        owl = Device(owlID)
        var firstAfterRestart: Int64?
        var wasCut = false
        owl.onBytes = {
            if firstAfterRestart == nil { firstAfterRestart = $0 }
            if $0 > size * 2 / 3, !wasCut { wasCut = true; fox.service.disconnect(from: owlID.peer) }
        }
        await connect(fox, to: owl)
        #expect(await Self.wait(polls: 30_000) { wasCut && progress.isPaused })
        #expect(await Self.wait { !fox.isConnected && !owl.isConnected })
        await connect(fox, to: owl)
        #expect(await Self.wait(polls: 60_000) { !results.isEmpty })
        #expect(throws: Never.self) { try results.first?.get() }
        #expect((firstAfterRestart ?? 0) > size / 4, "goes on where it was")
        #expect(try digest(of: owl.received["film.mov"]) == film.digest)
    }

    @Test func aSenderThatWasClosedSendsTheRest() async throws {
        let foxID = Identity("🦊 Fox"), owlID = Identity("🦉 Owl")
        var fox: Device? = Device(foxID)
        let owl = Device(owlID)
        defer { fox?.end(); owl.end() }
        await connect(fox!, to: owl)
        let film = try makeFile(300)

        owl.onBytes = { [weak fox] in if $0 > 100 << 20 { fox?.end(); fox?.service.disconnect(from: owlID.peer) } }
        let progress = fox!.service.sendFiles(files(film.url), to: owlID.peer) { _ in }[0]
        #expect(await Self.wait { progress.isPaused })
        // Its own copy is what counts from here.
        try FileManager.default.removeItem(at: film.url)
        owl.onBytes = nil
        fox = nil

        let again = Device(foxID)
        fox = again
        await connect(again, to: owl)
        #expect(await Self.wait { again.unfinishedFound })
        var results: [Result<Void, TransferSendError>] = []
        let rest = again.service.resumeSends(to: owlID.peer) { results.append($0) }
        #expect(rest.count == 1)
        #expect(await Self.wait { !results.isEmpty })
        #expect(try digest(of: owl.received["film.mov"]) == film.digest)
        #expect(await Self.wait {
            (try? FileManager.default.contentsOfDirectory(atPath: foxID.folder.appending(path: "out").path).isEmpty) == true
        }, "nothing is left behind")
    }

    /// Swiping the app away isn't the same as Cancel.
    @Test func aSenderThatWasSwipedAwaySendsTheRest() async throws {
        let foxID = Identity("🦊 Fox"), owlID = Identity("🦉 Owl")
        let uploads = EndableUploads()
        var fox: Device? = Device(foxID, uploads: uploads)
        let owl = Device(owlID)
        defer { fox?.end(); owl.end() }
        await connect(fox!, to: owl)
        let film = try makeFile(300)

        var results: [Result<Void, TransferSendError>] = []
        var isAway = false
        // The connection is still there when the uploads end.
        owl.onBytes = { [weak fox] in
            guard $0 > 100 << 20, !isAway else { return }
            isAway = true
            uploads.endBySystem()
            fox?.end()
        }
        _ = fox!.service.sendFiles(files(film.url), to: owlID.peer) { results.append($0) }
        #expect(await Self.wait { isAway })
        fox = nil
        owl.onBytes = nil
        #expect(results.isEmpty, "nobody cancelled it")

        let again = Device(foxID)
        fox = again
        await connect(again, to: owl)
        #expect(await Self.wait { again.unfinishedFound })
        var first: Int64?
        owl.onBytes = { if first == nil { first = $0 } }
        #expect(again.service.resumeSends(to: owlID.peer) { results.append($0) }.count == 1)
        #expect(await Self.wait { !results.isEmpty })
        #expect(try digest(of: owl.received["film.mov"]) == film.digest)
        // On a busy machine everything may have arrived before the cut took
        // effect. Then nothing is sent again, and there is no first byte.
        if let first { #expect(first > 90 << 20, "goes on where it was") }
        #expect(owl.abandoned == 0 && owl.started == 1)
    }

    /// Nothing listens at this port, so the second upload fails at once. That,
    /// not the end of the first, is what the app has to hear.
    @Test func stoppingAnUploadLeavesTheNextOneAlone() async throws {
        final class Listener: FileUploadEvents {
            var outcomes: [FileUploadOutcome] = []
            func uploadProgressed(itemKey: String, sentBytes: Int64, totalBytes: Int64) {}
            func uploadFinished(itemKey: String, outcome: FileUploadOutcome) { outcomes.append(outcome) }
        }
        let client = BackgroundURLSessionUploadClient(configuration: .ephemeral)
        let listener = Listener()
        client.events = listener
        let request = FileUploadRequest(
            endpoint: PeerEndpoint(host: "127.0.0.1", port: 1), serverKey: "", fileURL: try makeFile(1).url,
            headers: [:], itemKey: "a/0/regular", expectedBytes: 1 << 20)
        client.upload(request)
        client.cancelUploads(withPrefix: "a/")
        client.upload(request)
        #expect(await Self.wait { !listener.outcomes.isEmpty })
        guard listener.outcomes.count == 1, case .transport = listener.outcomes[0] else {
            Issue.record("got \(listener.outcomes)"); return
        }
    }

    @Test func severalTransfersRunSideBySide() async throws {
        let foxID = Identity("🦊 Fox"), owlID = Identity("🦉 Owl")
        let fox = Device(foxID)
        let owl = Device(owlID)
        defer { fox.end(); owl.end() }
        await connect(fox, to: owl)
        let films = try (0..<3).map { try makeFile(60, seed: UInt8($0 * 31)) }

        var done = 0
        for (index, film) in films.enumerated() {
            _ = fox.service.sendFiles(files(film.url, name: "\(index).mov"), to: owlID.peer) { if case .success = $0 { done += 1 } }
        }
        // And one the other way.
        let back = try makeFile(60, seed: 200)
        owl.resolver.endpoint = PeerEndpoint(host: "127.0.0.1", port: fox.server.port ?? 1)
        _ = owl.service.sendFiles(files(back.url, name: "back.mov"), to: foxID.peer) { if case .success = $0 { done += 1 } }

        #expect(await Self.wait { done == 4 })
        for (index, film) in films.enumerated() { #expect(try digest(of: owl.received["\(index).mov"]) == film.digest) }
        #expect(try digest(of: fox.received["back.mov"]) == back.digest)
        #expect(owl.started == 3)
    }

    @Test func cancellingWhileTheReceiverIsAwayTellsItLater() async throws {
        let foxID = Identity("🦊 Fox"), owlID = Identity("🦉 Owl")
        let fox = Device(foxID)
        var owl = Device(owlID)
        defer { fox.end(); owl.end() }
        await connect(fox, to: owl)
        let film = try makeFile(200)
        owl.onBytes = { [owl] in if $0 > 50 << 20 { owl.end() } }
        let progress = fox.service.sendFiles(files(film.url), to: owlID.peer) { _ in }[0]
        #expect(await Self.wait { progress.isPaused })
        progress.cancel()

        let incoming = owlID.folder.appending(path: "in").path
        #expect(try !FileManager.default.contentsOfDirectory(atPath: incoming).isEmpty)
        owl = Device(owlID)
        await connect(fox, to: owl)
        #expect(await Self.wait { (try? FileManager.default.contentsOfDirectory(atPath: incoming).isEmpty) == true })
    }
}
