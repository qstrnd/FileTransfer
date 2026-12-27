@testable import CoreNetworking
import CryptoKit
@testable import DataExchange
@testable import Domain
@testable import FileTransfer
import Foundation
import Network
import Testing
@testable import TransferFeature

/// Two complete transfer stacks over loopback: a real connection between them
/// and a real encrypted upload, as when both devices share a Wi-Fi.
@MainActor
@Suite(.serialized)
struct SendProgressTests {

    /// Knows where the other device's server is, as Bonjour would.
    private final class FixedResolver: PeerEndpointResolving {
        var endpoint: PeerEndpoint?
        func start() {}
        func stop() {}
        func cachedEndpoint(for deviceID: UUID) -> PeerEndpoint? { endpoint }
        func resolveEndpoint(for deviceID: UUID) async -> PeerEndpoint? { endpoint }
        func invalidate(deviceID: UUID) {}
    }

    /// The real sender, noting what the receiver reported.
    private final class ListeningSender: HTTPTransferSending {
        let real: HTTPTransferSendCoordinator
        var reports: [Int64] = []
        init(_ real: HTTPTransferSendCoordinator) { self.real = real }

        func setLocalIdentity(deviceID: UUID) { real.setLocalIdentity(deviceID: deviceID) }
        var isIdle: Bool { real.isIdle }
        var onIdle: (@MainActor () -> Void)? { get { real.onIdle } set { real.onIdle = newValue } }
        func peerReceived(_ bytes: Int64, ofItem itemKey: String, from peer: Peer) {
            reports.append(bytes)
            real.peerReceived(bytes, ofItem: itemKey, from: peer)
        }
        func sendMedia(_ files: [MediaFileToSend], to peer: Peer, endpoint: PeerEndpoint?, onItemCompleted: @escaping @MainActor (Result<Void, TransferSendError>) -> Void) -> [Progress] {
            real.sendMedia(files, to: peer, endpoint: endpoint, onItemCompleted: onItemCompleted)
        }
        func sendFiles(_ files: [FileToSend], to peer: Peer, endpoint: PeerEndpoint?, onItemCompleted: @escaping @MainActor (Result<Void, TransferSendError>) -> Void) -> [Progress] {
            real.sendFiles(files, to: peer, endpoint: endpoint, onItemCompleted: onItemCompleted)
        }
    }

    private final class Device: NearbySessionServiceDelegate {
        let peer: Peer
        let tokens = UploadTokenAuthorizer()
        let resolver = FixedResolver()
        private static var known: [UUID] = []
        let direct: NetworkNearbyService
        let server: HTTPFileTransferServer
        let sender: ListeningSender
        let service: HybridNearbyService
        var isConnected = false

        init(_ name: String) {
            let certificate = DeviceCertificate(key: P256.Signing.PrivateKey(), name: "Test")!
            peer = Peer(displayName: name, deviceID: certificate.deviceID)
            Self.known.append(certificate.deviceID)
            direct = NetworkNearbyService(certificate: certificate, knownDevices: { Self.known }, uploadAuthorizer: tokens, usesBonjour: false)
            server = HTTPFileTransferServer(
                authorizer: tokens, certificate: certificate,
                store: PartialTransferStore(folder: .temporaryDirectory.appending(path: UUID().uuidString)))
            sender = ListeningSender(HTTPTransferSendCoordinator(
                uploadGate: BackgroundURLSessionUploadClient(configuration: .ephemeral),
                endpointResolver: resolver, link: direct, authorizer: tokens))
            service = HybridNearbyService(
                direct: direct, server: server, endpointResolver: resolver,
                httpSender: sender, activityGate: nil, uploadAuthorizer: tokens, certificate: certificate)
            service.delegate = self
            service.start(displayName: name)
        }

        func didDiscover(peer: Peer) {}
        func didLose(peer: Peer) {}
        func didConnect(peer: Peer) { isConnected = true }
        func didDisconnect(peer: Peer) { isConnected = false }
        func didReceiveInvitation(from peer: Peer) { service.acceptInvitation(from: peer) }
        func didReceive(message: TransferMessage) {}
        func didReceiveFile(transferID: String, index: Int, totalCount: Int, at url: URL, name: String, from peer: Peer) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private static func wait(polls: Int = 3000, _ condition: () -> Bool) async -> Bool {
        for _ in 0..<polls {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }

    @Test func theReceiverDrivesTheSendersProgress() async throws {
        let fox = Device("🦊 Fox"), owl = Device("🦉 Owl")
        defer { fox.service.stop(); owl.service.stop() }
        #expect(await Self.wait { owl.direct.port != nil && (owl.server.port ?? 0) != 0 })
        fox.resolver.endpoint = PeerEndpoint(host: "127.0.0.1", port: owl.server.port ?? 1)
        fox.direct.devicesFound([.init(
            announcement: DeviceAnnouncement(of: owl.peer.deviceID!), name: owl.peer.displayName,
            endpoint: .hostPort(host: "127.0.0.1", port: owl.direct.port ?? 1))])
        fox.service.connect(to: owl.peer, isReconnect: false)
        #expect(await Self.wait {
            fox.isConnected && owl.isConnected && fox.tokens.outboundPass(for: owl.peer.deviceID!) != nil
        })

        // Large enough to take several reports, and takes no room on disk.
        let size: Int64 = 200 << 20
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).bin")
        FileManager.default.createFile(atPath: url.path, contents: nil)
        defer { try? FileManager.default.removeItem(at: url) }
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: UInt64(size))
        try handle.close()

        var results: [Result<Void, TransferSendError>] = []
        let progress = fox.service.sendFiles(
            [FileToSend(url: url, name: "film.mov", index: 0, total: 1)], to: owl.peer
        ) { results.append($0) }[0]
        #expect(await Self.wait { !results.isEmpty })

        #expect(throws: Never.self) { try results.first?.get() }
        #expect(progress.fractionCompleted == 1)
        // Reports take another way than the result, and can come after it.
        #expect(await Self.wait { fox.sender.reports.count >= 2 })
        let reports = fox.sender.reports
        #expect(reports == reports.sorted())
        #expect(reports.allSatisfy { $0 > 0 && $0 <= size })
    }
}
