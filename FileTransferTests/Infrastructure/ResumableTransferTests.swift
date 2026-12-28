@testable import CoreNetworking
@testable import CoreSystemInterfaces
@testable import CoreUtilities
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
        /// An app that was ended doesn't try again either.
        private var isEnded = false
        var events: (any FileUploadEvents)? { get { real.events } set { real.events = newValue } }

        func upload(_ request: FileUploadRequest) -> Progress {
            guard !isEnded else { return Progress(totalUnitCount: max(1, request.expectedBytes)) }
            keys.insert(request.itemKey)
            return real.upload(request)
        }
        func cancelUploads(withPrefix transferID: String) { real.cancelUploads(withPrefix: transferID) }
        func missingBytes(of request: FileUploadRequest) async -> MissingBytesAnswer {
            isEnded ? .failed(.cancelled) : await real.missingBytes(of: request)
        }
        func endBySystem() {
            isEnded = true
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
        /// Where to interrupt what arrives here. Not in `onBytes`, which runs
        /// whenever the main actor gets to it.
        let reception = ReceptionHold()
        let service: HybridNearbyService
        let background = Background()
        var isConnected = false
        var received: [String: URL] = [:]
        var started = 0
        var furthest: Int64 = 0
        var onBytes: ((Int64) -> Void)?
        var unfinishedFound = false
        var abandoned = 0

        var texts: [String] = []
        var screenStaysOn = false
        @MainActor private final class Screen { var onChange: (Bool) -> Void = { _ in } }

        init(
            _ identity: Identity, uploads: any FileUploadGate = BackgroundURLSessionUploadClient(configuration: .ephemeral),
            checksummer: any Checksumming = StreamingSHA256Hasher()
        ) {
            let screen = Screen()
            self.identity = identity
            direct = NetworkNearbyService(certificate: identity.certificate, knownDevices: { Self.known }, uploadAuthorizer: tokens, usesBonjour: false,
                keepScreenOn: { screen.onChange($0) })
            server = HTTPFileTransferServer(
                authorizer: tokens, certificate: identity.certificate,
                store: PartialTransferStore(folder: identity.folder.appending(path: "in")))
            service = HybridNearbyService(
                direct: direct, server: server, endpointResolver: resolver,
                httpSender: HTTPTransferSendCoordinator(
                    uploadGate: uploads,
                    endpointResolver: resolver, link: direct, checksummer: checksummer,
                    retryPolicy: TransferRetryPolicy(baseDelay: .milliseconds(50), maxDelay: .milliseconds(200)),
                    authorizer: tokens, store: UnfinishedSendStore(folder: identity.folder.appending(path: "out"))),
                activityGate: nil, uploadAuthorizer: tokens, backgroundKeeper: background,
                certificate: identity.certificate)
            server.wrapConnection = { [reception] in reception.connection($0) }
            Self.known.append(identity.certificate.deviceID)
            screen.onChange = { [weak self] in self?.screenStaysOn = $0 }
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
        func didReceive(message: TransferMessage) { texts.append(message.text) }
        func didReceiveMediaItem(
            transferID: String, index: Int, totalCount: Int, at url: URL, kind: MediaFileKind, fileName: String?, from peer: Peer
        ) { received["\(fileName ?? "") \(kind.rawValue)"] = url }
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

    /// - Parameter reachesServer: otherwise everything goes over the connection.
    private func connect(_ fox: Device, to owl: Device, reachesServer: Bool = true) async {
        #expect(await Self.wait { owl.direct.port != nil && (owl.server.port ?? 0) != 0 })
        fox.resolver.endpoint = reachesServer ? PeerEndpoint(host: "127.0.0.1", port: owl.server.port ?? 1) : nil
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
        owl.reception.interrupt(after: 100 << 20) { [owl] in owl.end() }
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

        owl.reception.interrupt(after: size / 3) { [owl] in owl.end() }
        var results: [Result<Void, TransferSendError>] = []
        let progress = fox.service.sendFiles(files(film.url), to: owlID.peer) { results.append($0) }[0]
        #expect(await Self.wait(polls: 30_000) { progress.isPaused })

        owl = Device(owlID)
        var firstAfterRestart: Int64?
        var wasCut = false
        owl.onBytes = { if firstAfterRestart == nil { firstAfterRestart = $0 } }
        owl.reception.interrupt(after: size / 3, then: .breakOff) {
            wasCut = true
            fox.service.disconnect(from: owlID.peer)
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

        owl.reception.interrupt(after: 100 << 20, then: .breakOff) { [weak fox] in
            fox?.end()
            fox?.service.disconnect(from: owlID.peer)
        }
        let progress = fox!.service.sendFiles(files(film.url), to: owlID.peer) { _ in }[0]
        #expect(await Self.wait { progress.isPaused })
        // Its own copy is what counts from here.
        try FileManager.default.removeItem(at: film.url)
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
        owl.reception.interrupt(after: 100 << 20, then: .breakOff) { [weak fox] in
            isAway = true
            uploads.endBySystem()
            fox?.end()
        }
        _ = fox!.service.sendFiles(files(film.url), to: owlID.peer) { results.append($0) }
        #expect(await Self.wait { isAway })
        fox = nil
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
        #expect((first ?? 0) > 90 << 20, "goes on where it was")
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
        owl.reception.interrupt(after: 50 << 20) { [owl] in owl.end() }
        let progress = fox.service.sendFiles(files(film.url), to: owlID.peer) { _ in }[0]
        #expect(await Self.wait { progress.isPaused })
        progress.cancel()

        let incoming = owlID.folder.appending(path: "in").path
        #expect(try !FileManager.default.contentsOfDirectory(atPath: incoming).isEmpty)
        owl = Device(owlID)
        await connect(fox, to: owl)
        #expect(await Self.wait { (try? FileManager.default.contentsOfDirectory(atPath: incoming).isEmpty) == true })
    }

    // MARK: - Folders

    /// `megabytes` in one file, and a few small things.
    private func makeFolder(_ megabytes: Int) throws -> (url: URL, digest: SHA256.Digest) {
        let folder = URL.temporaryDirectory.appending(path: "folder_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appending(path: "Day 1/Empty"), withIntermediateDirectories: true)
        let film = try makeFile(megabytes)
        try FileManager.default.moveItem(at: film.url, to: folder.appending(path: "Day 1/film.mov"))
        try Data("plan".utf8).write(to: folder.appending(path: "Plan.txt"))
        return (folder, film.digest)
    }

    private func expectFolder(_ url: URL?, _ digest: SHA256.Digest) throws {
        let url = try #require(url)
        #expect(url.lastPathComponent == "Trip" && url.isFolder)
        #expect(try Set(FileManager.default.subpathsOfDirectory(atPath: url.path)) == ["Day 1", "Day 1/Empty", "Day 1/film.mov", "Plan.txt"])
        #expect(try self.digest(of: url.appending(path: "Day 1/film.mov")) == digest)
    }

    private func leftOver(_ prefix: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: URL.temporaryDirectory.path)) ?? []).filter { $0.hasPrefix(prefix) }
    }

    @Test(arguments: [true, false])
    func aFolderArrivesAsAFolder(reachesServer: Bool) async throws {
        let owlID = Identity("🦉 Owl")
        let fox = Device(Identity("🦊 Fox")), owl = Device(owlID)
        defer { fox.end(); owl.end() }
        await connect(fox, to: owl, reachesServer: reachesServer)
        let trip = try makeFolder(20), note = try makeFile(1)
        let before = Set(leftOver("packed_"))
        var done = 0
        let progress = fox.service.sendFiles([
            FileToSend(url: trip.url, name: "Trip", index: 0, total: 2, isFolder: true),
            FileToSend(url: note.url, name: "note.bin", index: 1, total: 2),
        ], to: owlID.peer) { if case .success = $0 { done += 1 } }
        #expect(await Self.wait { done == 2 && owl.received.count == 2 })
        try expectFolder(owl.received["Trip"], trip.digest)
        #expect(try digest(of: owl.received["note.bin"]) == note.digest)
        #expect(owl.started == 1 && progress.allSatisfy { $0.fractionCompleted == 1 })
        #expect(await Self.wait { !owl.service.isReceiving && !owl.screenStaysOn && !fox.screenStaysOn })
        #expect(await Self.wait { Set(leftOver("packed_")).isSubset(of: before) }, "the packed folder is gone")
        #expect(FileManager.default.fileExists(atPath: trip.url.path), "the original stays")
    }

    @Test func aFolderGoesToSeveralDevicesAtOnce() async throws {
        let owlID = Identity("🦉 Owl"), catID = Identity("🐱 Cat")
        let fox = Device(Identity("🦊 Fox")), dog = Device(Identity("🐶 Dog")), owl = Device(owlID), cat = Device(catID)
        defer { for device in [fox, dog, owl, cat] { device.end() } }
        await connect(fox, to: owl)
        await connect(dog, to: cat)
        let trip = try makeFolder(20)
        let packer = FolderPacker()
        async let one = packer.archive(of: trip.url, named: "Trip")
        async let two = packer.archive(of: trip.url, named: "Trip")
        let archives = try await [one, two]
        #expect(archives[0] != archives[1] && FileManager.default.contentsEqual(atPath: archives[0].path, andPath: archives[1].path))
        for archive in archives { try FileManager.default.removeItem(at: archive) }

        let folder = FileToSend(url: trip.url, name: "Trip", index: 0, total: 1, isFolder: true)
        _ = fox.service.sendFiles([folder], to: owlID.peer) { _ in }
        _ = dog.service.sendFiles([folder], to: catID.peer) { _ in }
        #expect(await Self.wait { owl.received.count == 1 && cat.received.count == 1 })
        try expectFolder(owl.received["Trip"], trip.digest)
        try expectFolder(cat.received["Trip"], trip.digest)
    }

    @Test func aFolderSurvivesARestartOfTheSender() async throws {
        let foxID = Identity("🦊 Fox"), owlID = Identity("🦉 Owl")
        var fox: Device? = Device(foxID)
        let owl = Device(owlID)
        defer { fox?.end(); owl.end() }
        await connect(fox!, to: owl)
        let trip = try makeFolder(300)
        owl.reception.interrupt(after: 100 << 20, then: .breakOff) { [weak fox] in
            fox?.end()
            fox?.service.disconnect(from: owlID.peer)
        }
        let progress = fox!.service.sendFiles(
            [FileToSend(url: trip.url, name: "Trip", index: 0, total: 1, isFolder: true)], to: owlID.peer) { _ in }[0]
        #expect(await Self.wait { progress.isPaused })
        try FileManager.default.removeItem(at: trip.url)
        fox = nil

        let again = Device(foxID)
        fox = again
        await connect(again, to: owl)
        #expect(await Self.wait { again.unfinishedFound })
        _ = again.service.resumeSends(to: owlID.peer) { _ in }
        #expect(await Self.wait { !owl.received.isEmpty })
        try expectFolder(owl.received["Trip"], trip.digest)
    }

    @Test func aFolderThatIsGoneFails_andACancelledOneStops() async throws {
        let owlID = Identity("🦉 Owl")
        let fox = Device(Identity("🦊 Fox")), owl = Device(owlID)
        defer { fox.end(); owl.end() }
        await connect(fox, to: owl)
        var results: [Result<Void, TransferSendError>] = []
        let gone = URL.temporaryDirectory.appending(path: UUID().uuidString)
        _ = fox.service.sendFiles([FileToSend(url: gone, name: "Gone", index: 0, total: 1, isFolder: true)], to: owlID.peer) { results.append($0) }
        #expect(await Self.wait { results.count == 1 })
        #expect({ if case .failure(.sourceFileMissing) = results[0] { true } else { false } }())

        let trip = try makeFolder(200)
        let before = Set(leftOver("packed_"))
        fox.service.sendFiles(
            [FileToSend(url: trip.url, name: "Trip", index: 0, total: 1, isFolder: true)], to: owlID.peer) { results.append($0) }[0].cancel()
        #expect(await Self.wait { results.count == 2 })
        #expect({ if case .failure(.cancelled) = results[1] { true } else { false } }())
        #expect(await Self.wait { Set(leftOver("packed_")).isSubset(of: before) })
        #expect(owl.received.isEmpty)
    }

    @Test(arguments: ["content", "Content", "v1.2", "Trip.zip"]) func aFolderKeepsItsName(name: String) async throws {
        let trip = try makeFolder(1)
        defer { try? FileManager.default.removeItem(at: trip.url) }
        let archive = try await FolderPacker().archive(of: trip.url, named: name)
        let folder = try #require(await FolderUnpacker.unpack(archive, named: name))
        #expect(folder.lastPathComponent == name && folder.isDirectory)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == ["Day 1", "Plan.txt"])
        try? FileManager.default.removeItem(at: folder.deletingLastPathComponent())
    }

    /// What says it's a folder but isn't one arrives as it is.
    @Test func anArchiveThatCantBeUnpackedStays() async throws {
        let file = try makeFile(1)
        #expect(await FolderUnpacker.unpack(file.url, named: "Trip") == nil)
        #expect(try digest(of: file.url) == file.digest)
        let trip = try makeFolder(1)
        let archive = try await FolderPacker().archive(of: trip.url, named: "Trip")
        #expect(await FolderUnpacker.unpack(archive, named: "Trip", room: StorageRoom(available: { 0 })) == nil, "no room")
        #expect(FileManager.default.fileExists(atPath: archive.path))
        await #expect(throws: TransferSendError.noRoomToPack) {
            _ = try await FolderPacker(room: StorageRoom(available: { 0 })).archive(of: trip.url, named: "Trip")
        }
        try expectFolder(await FolderUnpacker.unpack(archive, named: "Trip"), trip.digest)
        #expect(!FileManager.default.fileExists(atPath: archive.path))
    }

    // MARK: - Over the connection

    @Test func withoutAServer_filesArriveIntact_inBothDirections() async throws {
        let foxID = Identity("🦊 Fox"), owlID = Identity("🦉 Owl")
        let fox = Device(foxID), owl = Device(owlID)
        defer { fox.end(); owl.end() }
        await connect(fox, to: owl, reachesServer: false)
        let big = try makeFile(20), empty = try makeFile(0)
        var done = 0
        let progress = fox.service.sendFiles([
            FileToSend(url: big.url, name: "big.bin", index: 0, total: 2), FileToSend(url: empty.url, name: "empty.bin", index: 1, total: 2),
        ], to: owlID.peer) { if case .success = $0 { done += 1 } }
        #expect(await Self.wait { done == 2 && owl.received.count == 2 })
        #expect(try digest(of: owl.received["big.bin"]) == big.digest && digest(of: owl.received["empty.bin"]) == empty.digest)
        #expect(owl.started == 1 && progress.allSatisfy { $0.fractionCompleted == 1 })
        #expect(await Self.wait { !owl.service.isReceiving && !fox.screenStaysOn && !owl.screenStaysOn })

        _ = owl.service.sendMedia([
            MediaFileToSend(url: big.url, logicalIndex: 0, logicalTotal: 1, kind: .livePhotoStill, suggestedName: "IMG_1"),
            MediaFileToSend(url: big.url, logicalIndex: 0, logicalTotal: 1, kind: .livePhotoVideo, suggestedName: "IMG_1"),
        ], to: foxID.peer) { _ in }
        #expect(await Self.wait { fox.received.count == 2 })
        for url in fox.received.values { #expect(try digest(of: url) == big.digest) }
    }

    @Test func withoutAServer_aReceiverThatWasClosedGetsTheRest() async throws {
        let foxID = Identity("🦊 Fox"), owlID = Identity("🦉 Owl")
        let fox = Device(foxID)
        var owl = Device(owlID)
        defer { fox.end(); owl.end() }
        await connect(fox, to: owl, reachesServer: false)
        let film = try makeFile(300)
        owl.reception.interrupt(after: 100 << 20) { [owl] in owl.end() }
        var results: [Result<Void, TransferSendError>] = []
        let progress = fox.service.sendFiles(files(film.url), to: owlID.peer) { results.append($0) }[0]
        #expect(await Self.wait { progress.isPaused })
        #expect(results.isEmpty)

        owl = Device(owlID)
        var first: Int64?
        owl.onBytes = { if first == nil { first = $0 } }
        await connect(fox, to: owl, reachesServer: false)
        #expect(await Self.wait { !results.isEmpty })
        #expect(try digest(of: owl.received["film.mov"]) == film.digest)
        #expect((first ?? 0) > 90 << 20, "goes on where it was")
    }

    /// The other device's network changed, or a router keeps the two apart.
    @Test func whenTheServerIsLost_theConnectionTakesOverWhereItWas() async throws {
        let foxID = Identity("🦊 Fox"), owlID = Identity("🦉 Owl")
        let fox = Device(foxID), owl = Device(owlID)
        defer { fox.end(); owl.end() }
        await connect(fox, to: owl)
        let wifi = WiFi(to: owl.server.port ?? 1, bytesPerSecond: 200_000_000, delay: 0)
        defer { wifi.stop() }
        #expect(await Self.wait { wifi.port != nil })
        fox.resolver.endpoint = PeerEndpoint(host: "127.0.0.1", port: wifi.port ?? 1)
        let film = try makeFile(300)
        var results: [Result<Void, TransferSendError>] = []
        var isCut = false, first: Int64?
        owl.onBytes = { if isCut, first == nil { first = $0 } }
        owl.reception.interrupt(after: 100 << 20) {
            isCut = true
            wifi.stop()
        }
        let progress = fox.service.sendFiles(files(film.url), to: owlID.peer) { results.append($0) }[0]
        #expect(await Self.wait { !results.isEmpty })
        #expect(isCut && !progress.isPaused)
        #expect(try digest(of: owl.received["film.mov"]) == film.digest)
        #expect((first ?? 0) > 90 << 20, "goes on where it was")
        #expect(owl.started == 1 && fox.isConnected)
    }

    /// Weak Wi-Fi: every connection to the server breaks after a while.
    @Test func aNetworkThatKeepsBreakingOnlyMakesItSlower() async throws {
        let foxID = Identity("🦊 Fox"), owlID = Identity("🦉 Owl")
        let fox = Device(foxID), owl = Device(owlID)
        defer { fox.end(); owl.end() }
        await connect(fox, to: owl)
        let wifi = WiFi(to: owl.server.port ?? 1, bytesPerSecond: 50_000_000, delay: 0.02, breaksEvery: 25 << 20)
        defer { wifi.stop() }
        #expect(await Self.wait { wifi.port != nil })
        fox.resolver.endpoint = PeerEndpoint(host: "127.0.0.1", port: wifi.port ?? 1)
        let film = try makeFile(120), photos = try (0..<8).map { _ in try makeFile(2) }
        let all = [film] + photos
        var results: [Result<Void, TransferSendError>] = []
        _ = fox.service.sendFiles(all.enumerated().map {
            FileToSend(url: $1.url, name: "\($0).bin", index: $0, total: all.count)
        }, to: owlID.peer) { results.append($0) }
        #expect(await Self.wait { results.count == all.count && owl.received.count == all.count })
        for result in results { #expect(throws: Never.self) { try result.get() } }
        for (index, file) in all.enumerated() { #expect(try digest(of: owl.received["\(index).bin"]) == file.digest) }
        #expect(owl.started == 1)
    }

    @Test func withoutAServer_cancellingDropsTheBatch() async throws {
        let foxID = Identity("🦊 Fox"), owlID = Identity("🦉 Owl")
        let fox = Device(foxID), owl = Device(owlID)
        defer { fox.end(); owl.end() }
        await connect(fox, to: owl, reachesServer: false)
        let url = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).bin")
        // 4 GB that takes no space.
        FileManager.default.createFile(atPath: url.path, contents: nil)
        defer { try? FileManager.default.removeItem(at: url) }
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: 4 << 30)
        try handle.close()
        owl.reception.stop(after: 10 << 20)
        var outcome: Result<Void, TransferSendError>?
        let progress = fox.service.sendFiles(files(url), to: owlID.peer) { outcome = $0 }[0]
        #expect(await Self.wait { owl.service.isReceiving && progress.completedUnitCount > 0 })
        #expect(fox.screenStaysOn && owl.screenStaysOn)
        progress.cancel()
        #expect(await Self.wait { outcome != nil })
        owl.reception.letGo()
        #expect(await Self.wait { owl.abandoned == 1 && !owl.service.isReceiving && !fox.screenStaysOn && !owl.screenStaysOn })
        guard case .failure(.cancelled) = outcome else { Issue.record("got \(String(describing: outcome))"); return }
        #expect(owl.received.isEmpty)
        let incoming = owlID.folder.appending(path: "in").path
        #expect(await Self.wait { (try? FileManager.default.contentsOfDirectory(atPath: incoming).isEmpty) == true })
        // The connection is still good.
        fox.service.send(text: "ok", to: owlID.peer)
        #expect(await Self.wait { owl.texts == ["ok"] })
    }

    /// Nonsense on one stream harms neither the app nor the connection.
    @Test func nonsenseInsteadOfAnUploadIsTurnedDown() async throws {
        let foxID = Identity("🦊 Fox"), owlID = Identity("🦉 Owl")
        let fox = Device(foxID), owl = Device(owlID)
        defer { fox.end(); owl.end() }
        await connect(fox, to: owl, reachesServer: false)
        let connection = try #require(fox.direct.connection(to: owlID.peer))
        let long = "PUT /v1/transfer HTTP/1.1\r\nA: " + String(repeating: "a", count: 200_000)
        for nonsense in ["\r\n\r\n", "GET / HTTP/1.1\r\n\r\n", "PUT /v1/transfer HTTP/1.1\r\nContent-Length: -5\r\n\r\n", "🦊\r\n\r\n", long] {
            let stream = try await connection.openStream()
            try await PeerChannel.send(.upload, on: stream, over: connection)
            try? await stream.send(Data(nonsense.utf8))
            let answer = try? await stream.receive(atLeast: 1, atMost: 100).content
            #expect(answer?.starts(with: Data("HTTP/1.1 2".utf8)) != true, "\(nonsense.prefix(40))")
        }
        fox.service.send(text: "ok", to: owlID.peer)
        #expect(await Self.wait { owl.texts == ["ok"] && !owl.service.isReceiving })
        #expect(owl.received.isEmpty && fox.isConnected && owl.isConnected)
    }

    // MARK: - Checksums that follow

    private final class SlowChecksummer: Checksumming, @unchecked Sendable {
        private let gate = AsyncStream.makeStream(of: String?.self)
        /// - Parameter instead: a wrong one.
        func finish(instead: String? = nil) { gate.continuation.yield(instead); gate.continuation.finish() }
        func sha256Hex(of fileURL: URL) async throws -> String {
            for await wrong in gate.stream { if let wrong { return wrong } }
            return try await StreamingSHA256Hasher().sha256Hex(of: fileURL)
        }
    }

    @Test(arguments: [true, false])
    func aLargeFileIsOnItsWayBeforeItsChecksumIsKnown(reachesServer: Bool) async throws {
        let checksummer = SlowChecksummer()
        let foxID = Identity("🦊 Fox"), owlID = Identity("🦉 Owl")
        let fox = Device(foxID, checksummer: checksummer), owl = Device(owlID)
        defer { fox.end(); owl.end() }
        await connect(fox, to: owl, reachesServer: reachesServer)
        let film = try makeFile(60)
        var results: [Result<Void, TransferSendError>] = []
        _ = fox.service.sendFiles(files(film.url), to: owlID.peer) { results.append($0) }
        #expect(await Self.wait { owl.furthest > 0 && !owl.service.isReceiving })
        #expect(owl.received.isEmpty && results.isEmpty, "nobody knows yet whether it's right")
        checksummer.finish()
        #expect(await Self.wait { !results.isEmpty && !owl.received.isEmpty })
        #expect(try digest(of: owl.received["film.mov"]) == film.digest)
    }

    @Test func aFileThatDoesntMatchItsChecksum_isNeverHandedOver() async throws {
        let checksummer = SlowChecksummer()
        let foxID = Identity("🦊 Fox"), owlID = Identity("🦉 Owl")
        let fox = Device(foxID, checksummer: checksummer), owl = Device(owlID)
        defer { fox.end(); owl.end() }
        await connect(fox, to: owl)
        var results: [Result<Void, TransferSendError>] = []
        _ = fox.service.sendFiles(files(try makeFile(20).url), to: owlID.peer) { results.append($0) }
        #expect(await Self.wait { owl.furthest > 0 && !owl.service.isReceiving })
        checksummer.finish(instead: String(repeating: "0", count: 64))
        #expect(await Self.wait { !results.isEmpty })
        #expect(throws: TransferSendError.self) { try results.first?.get() }
        #expect(owl.received.isEmpty)
    }

    // MARK: - Reconnecting

    /// What was on the old connection must not wait there for its time to run out.
    @Test func aReconnectGoesOnAtOnce_overTheConnection() async throws {
        let foxID = Identity("🦊 Fox"), owlID = Identity("🦉 Owl")
        let fox = Device(foxID), owl = Device(owlID)
        defer { fox.end(); owl.end() }
        await connect(fox, to: owl, reachesServer: false)
        let film = try makeFile(200)
        var wasCut = false, screenStayedOn = false
        owl.reception.interrupt(after: 50 << 20) { [fox] in
            wasCut = true
            fox.direct.disconnect(from: owlID.peer)
            screenStayedOn = fox.screenStaysOn
        }
        var results: [Result<Void, TransferSendError>] = []
        _ = fox.service.sendFiles(files(film.url), to: owlID.peer) { results.append($0) }
        #expect(await Self.wait { wasCut && !fox.isConnected && !owl.isConnected })
        #expect(!screenStayedOn, "nothing is left on the old connection")
        await connect(fox, to: owl, reachesServer: false)
        // Well before the minute an upload may stand still.
        #expect(await Self.wait(polls: 2000) { !results.isEmpty })
        #expect(throws: Never.self) { try results.first?.get() }
        #expect(try digest(of: owl.received["film.mov"]) == film.digest)
    }

    // MARK: - Forgetting

    /// It may otherwise finish what it began, also without a connection.
    @Test func aForgottenDeviceHasToAskAgain_alsoWhenItWasAway() async throws {
        let foxID = Identity("🦊 Fox"), owlID = Identity("🦉 Owl")
        let fox = Device(foxID), owl = Device(owlID)
        defer { fox.end(); owl.end() }
        await connect(fox, to: owl)
        let pass = try #require(fox.tokens.outboundPass(for: owlID.peer.deviceID!))
        let film = try makeFile(300)
        var isAway = false
        owl.reception.interrupt(after: 50 << 20) { [fox, owl] in
            isAway = true
            fox.direct.stop()
            owl.service.forget(foxID.peer)
        }
        let progress = fox.service.sendFiles(files(film.url), to: owlID.peer) { _ in }[0]
        #expect(await Self.wait { isAway && progress.isPaused && !owl.service.isReceiving })
        let furthest = owl.furthest
        let item = IncomingTransferItemInfo(
            transferID: "other", index: 0, total: 1, payload: .file, kind: .regular, fileName: "a.txt", fileExtension: "txt")
        var headers = TransferHTTPHeaders.encode(item: item, senderID: foxID.peer.deviceID!, sha256Hex: String(repeating: "0", count: 64))
        headers[TransferHTTPHeaders.auth] = pass.token
        let answer = await BackgroundURLSessionUploadClient(configuration: .ephemeral).missingBytes(of: FileUploadRequest(
            endpoint: fox.resolver.endpoint, serverKey: pass.serverKey, fileURL: film.url, headers: headers, itemKey: "a", expectedBytes: 1))
        #expect(answer == .failed(.rejected(status: 403)))
        #expect(owl.received.isEmpty && owl.furthest == furthest)
    }
}
