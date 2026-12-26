@testable import CoreNetworking
@testable import CoreSystemInterfaces
import CryptoKit
@testable import DataExchange
@testable import Domain
import Foundation
import Network
@testable import Storage
import Testing

/// How fast the whole stack is, from tapping Send to the last file stored:
/// `TEST_RUNNER_FT_BENCHMARK=1 xcodebuild test …`. Both devices run in this
/// process, either directly or over `WiFi`, which adds the delay and the speed
/// limit of a real network. Prints lines that start with "BENCH".
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["FT_BENCHMARK"] != nil))
struct TransferBenchmark {
    private final class Resolver: PeerEndpointResolving {
        var endpoint: PeerEndpoint?
        func start() {}
        func stop() {}
        func cachedEndpoint(for deviceID: UUID) -> PeerEndpoint? { endpoint }
        func resolveEndpoint(for deviceID: UUID) async -> PeerEndpoint? { endpoint }
        func invalidate(deviceID: UUID) {}
    }

    private final class Background: BackgroundTimeGate {
        var hasActiveWork = false
        var progress: @MainActor () -> (done: Int64, total: Int64) = { (0, 0) }
        var isDone: @MainActor () -> Bool = { true }
        var onSystemDisplay: (@MainActor (Bool) -> Void)?
        func renew() {}
    }

    private final class Device: NearbySessionServiceDelegate {
        let peer: Peer
        let tokens = UploadTokenAuthorizer()
        let resolver = Resolver()
        private static var known: [UUID] = []
        let direct: NetworkNearbyService
        let server: HTTPFileTransferServer
        let service: HybridNearbyService
        let folder = URL.temporaryDirectory.appending(path: "bench_\(UUID().uuidString)")
        var isConnected = false
        var received: [URL] = []
        var firstByte: ContinuousClock.Instant?

        init(_ name: String, uploads: any FileUploadGate) {
            let certificate = DeviceCertificate(key: P256.Signing.PrivateKey(), name: "Test")!
            peer = Peer(displayName: name, deviceID: certificate.deviceID)
            Self.known.append(certificate.deviceID)
            direct = NetworkNearbyService(certificate: certificate, knownDevices: { Self.known }, uploadAuthorizer: tokens, usesBonjour: false)
            server = HTTPFileTransferServer(
                authorizer: tokens, certificate: certificate, store: PartialTransferStore(folder: folder.appending(path: "in")))
            service = HybridNearbyService(
                direct: direct, server: server, endpointResolver: resolver,
                httpSender: HTTPTransferSendCoordinator(
                    uploadGate: uploads, endpointResolver: resolver, link: direct,
                    authorizer: tokens, store: UnfinishedSendStore(folder: folder.appending(path: "out"))),
                activityGate: nil, uploadAuthorizer: tokens, backgroundKeeper: Background(), certificate: certificate)
            service.delegate = self
            service.start(displayName: name)
        }

        func end() {
            direct.stop(); server.stop()
            for url in received { try? FileManager.default.removeItem(at: url) }
            try? FileManager.default.removeItem(at: folder)
        }
        func didDiscover(peer: Peer) {}
        func didLose(peer: Peer) {}
        func didConnect(peer: Peer) { isConnected = true }
        func didDisconnect(peer: Peer) { isConnected = false }
        func didReceiveInvitation(from peer: Peer) { service.acceptInvitation(from: peer) }
        func didReceive(message: TransferMessage) {}
        func didStartReceivingFile(transferID: String, totalCount: Int, from peer: Peer) { firstByte = firstByte ?? .now }
        func didReceiveFile(transferID: String, index: Int, totalCount: Int, at url: URL, name: String, from peer: Peer) { received.append(url) }
    }

    /// The main thread, asked every few milliseconds how long it was busy.
    @MainActor private final class Stall {
        private(set) var longest = Duration.zero
        private var task: Task<Void, Never>?
        init() {
            task = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    let start = ContinuousClock.now
                    try? await Task.sleep(for: .milliseconds(5))
                    guard let self else { return }
                    longest = max(longest, .now - start - .milliseconds(5))
                }
            }
        }
        func stop() { task?.cancel() }
    }

    private func wait(_ condition: () -> Bool) async {
        while !condition() { try? await Task.sleep(for: .milliseconds(5)) }
    }

    struct Load: Sendable, CustomTestStringConvertible {
        let name: String, files: Int, bytes: Int, wifi: Bool
        /// Everything over the connection between the two, as when they share no
        /// network.
        var isDirect = false
        /// A small file is sent a second later. How long does it take?
        var isJoined = false
        var testDescription: String { name }
    }
    nonisolated static let loads = all.filter { load in
        ProcessInfo.processInfo.environment["FT_BENCHMARK_ONLY"].map { $0.isEmpty || load.name.contains($0) } ?? true
    }
    nonisolated private static let all = [
        Load(name: "1 film of 1 GB, no network", files: 1, bytes: 1 << 30, wifi: false),
        Load(name: "300 photos of 3 MB, no network", files: 300, bytes: 3 << 20, wifi: false),
        Load(name: "1 film of 1 GB, Wi-Fi", files: 1, bytes: 1 << 30, wifi: true),
        Load(name: "300 photos of 3 MB, Wi-Fi", files: 300, bytes: 3 << 20, wifi: true),
        Load(name: "1000 files of 50 KB, Wi-Fi", files: 1000, bytes: 50 << 10, wifi: true),
        Load(name: "300 photos of 3 MB, no Wi-Fi in common", files: 300, bytes: 3 << 20, wifi: false, isDirect: true),
        Load(name: "1 film of 1 GB, no Wi-Fi in common", files: 1, bytes: 1 << 30, wifi: false, isDirect: true),
        Load(name: "300 photos, joined by a small file, Wi-Fi", files: 300, bytes: 3 << 20, wifi: true, isJoined: true),
    ]

    @Test(arguments: loads) func measure(_ load: Load) async throws {
        let isBackground = ProcessInfo.processInfo.environment["FT_BENCHMARK"] == "background"
        let uploads = BackgroundURLSessionUploadClient(configuration: isBackground
            ? .background(withIdentifier: "bench.\(UUID().uuidString)") : .ephemeral)
        let fox = Device("🦊 Fox", uploads: uploads)
        let owl = Device("🦉 Owl", uploads: BackgroundURLSessionUploadClient(configuration: .ephemeral))
        defer { fox.end(); owl.end() }
        await wait { owl.direct.port != nil && (owl.server.port ?? 0) != 0 }
        let wifi = load.wifi ? WiFi(to: owl.server.port!, bytesPerSecond: 100_000_000, delay: 0.004) : nil
        if let wifi { await wait { wifi.port != nil } }
        defer { wifi?.stop() }
        if !load.isDirect { fox.resolver.endpoint = PeerEndpoint(host: "127.0.0.1", port: wifi?.port ?? owl.server.port!) }
        fox.direct.devicesFound([.init(
            announcement: DeviceAnnouncement(of: owl.peer.deviceID!), name: owl.peer.displayName,
            endpoint: .hostPort(host: "127.0.0.1", port: owl.direct.port!))])
        fox.service.connect(to: owl.peer, isReconnect: false)
        await wait { fox.isConnected && owl.isConnected && fox.tokens.outboundPass(for: owl.peer.deviceID!) != nil }

        let files = try (0..<load.files).map { index in
            let url = URL.temporaryDirectory.appending(path: "bench_\(UUID().uuidString).bin")
            try Self.random(load.bytes).write(to: url)
            return FileToSend(url: url, name: "\(index).bin", index: index, total: load.files)
        }
        defer { for file in files { try? FileManager.default.removeItem(at: file.url) } }
        let stall = Stall()
        let start = ContinuousClock.now
        var done = 0
        _ = fox.service.sendFiles(files, to: owl.peer) { _ in done += 1 }
        if load.isJoined {
            try await Task.sleep(for: .seconds(1))
            let url = URL.temporaryDirectory.appending(path: "bench_\(UUID().uuidString).bin")
            try Self.random(50 << 10).write(to: url)
            defer { try? FileManager.default.removeItem(at: url) }
            let start = ContinuousClock.now
            var isThere = false
            _ = fox.service.sendFiles([FileToSend(url: url, name: "small", index: 0, total: 1)], to: owl.peer) { _ in isThere = true }
            await wait { isThere }
            print(String(format: "BENCH the small file took %.2f s", (.now - start) / .seconds(1)))
        }
        await wait { done == load.files && owl.received.count >= load.files }
        let time = ContinuousClock.now - start
        stall.stop()
        let megabytes = Double(load.files * load.bytes) / 1e6
        print(String(format: "BENCH %@ | %.2f s | %.0f MB/s | first byte %.0f ms | main thread busy up to %.0f ms",
                     load.name, time / .seconds(1), megabytes / (time / .seconds(1)),
                     ((owl.firstByte ?? start) - start) / .milliseconds(1), stall.longest / .milliseconds(1)))
        #expect(owl.received.count >= load.files)
    }

    private static func random(_ count: Int) -> Data {
        var data = Data(count: count)
        data.withUnsafeMutableBytes { bytes in
            var value = UInt64.random(in: 1...UInt64.max)
            let words = bytes.bindMemory(to: UInt64.self)
            for index in words.indices { value = value &* 6364136223846793005 &+ 1442695040888963407; words[index] = value }
        }
        return data
    }
}

/// Passes TCP connections on to a local port like a wireless network would:
/// everything takes a while, and all connections share one speed.
nonisolated final class WiFi: @unchecked Sendable {
    private let queue = DispatchQueue(label: "wifi")
    private let listener: NWListener
    private let bytesPerSecond: Double, delay: Double
    /// When the air is free again.
    private var free = DispatchTime.now()
    private let lock = NSLock()
    private var ready: UInt16?
    var port: UInt16? { lock.withLock { ready } }

    /// On `queue`.
    private var open: [NWConnection] = []
    private var untilBreak: Int
    private let breaksEvery: Int

    /// - Parameter breaksEvery: all connections break each time this many bytes went through.
    init(to port: UInt16, bytesPerSecond: Double, delay: Double, breaksEvery: Int = .max) {
        self.breaksEvery = breaksEvery
        untilBreak = breaksEvery
        self.bytesPerSecond = bytesPerSecond
        self.delay = delay
        listener = try! NWListener(using: .tcp)
        listener.stateUpdateHandler = { [weak self] state in
            guard let self, case .ready = state else { return }
            lock.withLock { self.ready = self.listener.port?.rawValue }
        }
        listener.newConnectionHandler = { [weak self] near in
            guard let self else { return }
            let far = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
            near.start(queue: queue)
            far.start(queue: queue)
            open += [near, far]
            // Opening a connection takes a round trip of its own.
            queue.asyncAfter(deadline: .now() + 2 * delay) {
                self.pass(from: near, to: far, Way())
                self.pass(from: far, to: near, Way())
            }
        }
        listener.start(queue: queue)
    }

    func stop() {
        listener.cancel()
        queue.async { self.cut() }
    }

    private func cut() {
        open.forEach { $0.forceCancel() }
        open = []
    }

    private final class Way { var onTheWay = 0; var isWaiting = false; var isOver = false }

    private func pass(from: NWConnection, to: NWConnection, _ way: Way) {
        from.receive(minimumIncompleteLength: 1, maximumLength: 64 << 10) { [self] data, _, isOver, error in
            let count = data?.count ?? 0
            untilBreak -= count
            if untilBreak < 0 {
                untilBreak = breaksEvery
                return cut()
            }
            free = max(free, .now()) + Double(count) / bytesPerSecond
            way.onTheWay += count
            queue.asyncAfter(deadline: free + delay) { [self] in
                to.send(content: data, contentContext: isOver ? .finalMessage : .defaultMessage, isComplete: isOver, completion: .contentProcessed { _ in })
                way.onTheWay -= count
                if way.isWaiting { way.isWaiting = false; pass(from: from, to: to, way) }
            }
            guard !isOver, error == nil else {
                if error != nil { to.cancel() }
                return
            }
            // About what a network holds, buffers included.
            if way.onTheWay > 2 << 20 { way.isWaiting = true } else { pass(from: from, to: to, way) }
        }
    }
}
