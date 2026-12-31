@testable import CoreNetworking
@testable import CoreSystemInterfaces
import CryptoKit
@testable import DataExchange
@testable import Domain
import Foundation
import Network
@testable import Storage
import Testing

/// Encrypt Files, with real connections between two devices in this process.
@MainActor
@Suite(.serialized)
struct EncryptionSwitchTests {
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
        private static var known: [UUID] = []
        let peer: Peer
        let tokens = UploadTokenAuthorizer()
        let resolver = Resolver()
        let direct: NetworkNearbyService
        let server: HTTPFileTransferServer
        let service: HybridNearbyService
        let folder = URL.temporaryDirectory.appending(path: "encryption_\(UUID().uuidString)")
        var isConnected = false
        var received: [URL] = []
        /// Whether each connection to the server was encrypted.
        var connections: [Bool] = []
        var onBytes: (() -> Void)?

        init(_ name: String, encrypts: Bool) {
            let certificate = DeviceCertificate(key: P256.Signing.PrivateKey(), name: "Test")!
            peer = Peer(displayName: name, deviceID: certificate.deviceID)
            Self.known.append(certificate.deviceID)
            direct = NetworkNearbyService(certificate: certificate, knownDevices: { Self.known }, uploadAuthorizer: tokens, usesBonjour: false)
            server = HTTPFileTransferServer(
                authorizer: tokens, certificate: certificate, store: PartialTransferStore(folder: folder.appending(path: "in")))
            service = HybridNearbyService(
                direct: direct, server: server, endpointResolver: resolver,
                httpSender: HTTPTransferSendCoordinator(
                    uploadGate: BackgroundURLSessionUploadClient(configuration: .ephemeral), endpointResolver: resolver, link: direct,
                    retryPolicy: TransferRetryPolicy(baseDelay: .milliseconds(50), maxDelay: .milliseconds(200)),
                    authorizer: tokens, store: UnfinishedSendStore(folder: folder.appending(path: "out"))),
                activityGate: nil, uploadAuthorizer: tokens, backgroundKeeper: Background(), certificate: certificate)
            server.wrapConnection = { [weak self] in
                self?.connections.append($0.isEncrypted)
                return $0
            }
            service.delegate = self
            service.setEncryptsFiles(encrypts)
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
        func didReceiveBytes(_ bytes: Int64, of size: Int64, ofItem itemKey: String, from peer: Peer) { onBytes?() }
        func didReceiveFile(transferID: String, index: Int, totalCount: Int, at url: URL, name: String, from peer: Peer) { received.append(url) }
    }

    private func wait(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<3000 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }

    private func connect(_ fox: Device, to owl: Device, owlTakesPlain: Bool) async {
        #expect(await wait {
            owl.direct.port != nil && (owl.server.port ?? 0) != 0 && (owl.server.plainPort != nil) == owlTakesPlain
        })
        fox.resolver.endpoint = PeerEndpoint(host: "127.0.0.1", port: owl.server.port ?? 1)
        fox.direct.devicesFound([.init(
            announcement: DeviceAnnouncement(of: owl.peer.deviceID!), name: owl.peer.displayName,
            endpoint: .hostPort(host: "127.0.0.1", port: owl.direct.port ?? 1))])
        fox.service.connect(to: owl.peer, isReconnect: false)
        #expect(await wait {
            fox.isConnected && owl.isConnected && fox.tokens.outboundPass(for: owl.peer.deviceID!)?.plainPort == owl.server.plainPort
                && fox.tokens.outboundPass(for: owl.peer.deviceID!) != nil
        })
    }

    private func file(megabytes: Int) throws -> (url: URL, data: Data) {
        var data = Data(count: megabytes << 20)
        data.withUnsafeMutableBytes { bytes in
            var value: UInt64 = 42
            let words = bytes.bindMemory(to: UInt64.self)
            for index in words.indices { value = value &* 6364136223846793005 &+ 1442695040888963407; words[index] = value }
        }
        let url = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).bin")
        try data.write(to: url)
        return (url, data)
    }

    /// 1 MB comes with its checksum, 20 MB is told it afterwards.
    @Test(arguments: [(false, false, 1), (false, false, 20), (true, false, 1), (false, true, 1), (true, true, 1)])
    func filesAreOnlyUnencryptedWhenBothDevicesWantThat(sender: Bool, receiver: Bool, megabytes: Int) async throws {
        let fox = Device("🦊 Fox", encrypts: sender), owl = Device("🦉 Owl", encrypts: receiver)
        defer { fox.end(); owl.end() }
        await connect(fox, to: owl, owlTakesPlain: !receiver)
        let file = try file(megabytes: megabytes)
        defer { try? FileManager.default.removeItem(at: file.url) }

        var results: [Result<Void, TransferSendError>] = []
        _ = fox.service.sendFiles([FileToSend(url: file.url, name: "film.mov", index: 0, total: 1)], to: owl.peer) { results.append($0) }

        #expect(await wait { results.count == 1 && owl.received.count == 1 })
        #expect(throws: Never.self) { try results.first?.get() }
        #expect(try Data(contentsOf: #require(owl.received.first)) == file.data)
        // An upload that stands still goes on over the connection between the
        // two, which is always encrypted. So on a busy machine there can be both.
        #expect(owl.connections.contains(false) == !(sender || receiver))
    }

    /// What's on its way breaks off, and the rest follows encrypted.
    @Test func turningItOnWhileReceiving_encryptsTheRest() async throws {
        let fox = Device("🦊 Fox", encrypts: false), owl = Device("🦉 Owl", encrypts: false)
        defer { fox.end(); owl.end() }
        await connect(fox, to: owl, owlTakesPlain: true)
        let file = try file(megabytes: 200)
        defer { try? FileManager.default.removeItem(at: file.url) }
        owl.onBytes = { [weak owl] in
            owl?.onBytes = nil
            owl?.service.setEncryptsFiles(true)
        }

        var results: [Result<Void, TransferSendError>] = []
        _ = fox.service.sendFiles([FileToSend(url: file.url, name: "film.mov", index: 0, total: 1)], to: owl.peer) { results.append($0) }

        #expect(await wait { results.count == 1 && owl.received.count == 1 })
        #expect(throws: Never.self) { try results.first?.get() }
        #expect(try Data(contentsOf: #require(owl.received.first)) == file.data)
        #expect(owl.server.plainPort == nil)
        #expect(fox.tokens.outboundPass(for: owl.peer.deviceID!)?.plainPort == nil)
    }

    // MARK: - Proof

    private let headers = ["X-FT-Transfer-ID": "t1", "X-FT-Index": "0", "X-FT-SHA256": "abc"]

    @Test func aProofFitsOnlyWhatItWasMadeFor() {
        let proof = UploadProof.make(token: "secret", headers: headers, bytes: 5)
        let digest = UploadProof.digest(of: "secret")
        func isRight(_ headers: [String: String], _ digest: String, bytes: Int64 = 5) -> Bool {
            UploadProof.isRight(proof, tokenDigest: digest, headers: headers, bytes: bytes)
        }
        // As it arrives: lowercase names, and headers the system added.
        let arrived = Dictionary(uniqueKeysWithValues: headers.map { ($0.key.lowercased(), $0.value) })
            .merging(["host": "10.0.0.2", "x-ft-size": "5", "x-ft-proof": proof]) { $1 }
        #expect(isRight(arrived, digest))
        #expect(!isRight(arrived, UploadProof.digest(of: "guess")))
        #expect(!isRight(arrived, digest, bytes: 6))
        #expect(!isRight(arrived.merging(["x-ft-sha256": "abd"]) { $1 }, digest))
        #expect(!isRight(arrived.merging(["x-ft-folder": "1"]) { $1 }, digest))
        #expect(!UploadProof.isRight("nonsense", tokenDigest: digest, headers: headers, bytes: 5))
        #expect(!proof.contains("secret"))
    }

    /// Everyone on the network could have read it there.
    @Test func theTokenItselfOpensNothingWithoutEncryption() async throws {
        let owl = Device("🦉 Owl", encrypts: false), fox = UUID()
        defer { owl.end() }
        #expect(await wait { owl.server.plainPort != nil })
        let token = owl.tokens.issueToken(for: fox, name: "🦊 Fox"), body = Data("hello".utf8)
        let info = IncomingTransferItemInfo(
            transferID: "t1", index: 0, total: 1, payload: .file, kind: .regular, fileName: "a.txt", fileExtension: "txt")
        var headers = TransferHTTPHeaders.encode(
            item: info, senderID: fox, sha256Hex: SHA256.hash(data: body).map { String(format: "%02x", $0) }.joined())

        func status(_ extra: [String: String]) async throws -> Int? {
            var request = URLRequest(url: URL(string: "http://127.0.0.1:\(owl.server.plainPort!)/v1/transfer")!)
            request.httpMethod = "PUT"
            for (name, value) in headers.merging(extra, uniquingKeysWith: { $1 }) { request.setValue(value, forHTTPHeaderField: name) }
            return (try await URLSession.shared.upload(for: request, from: body).1 as? HTTPURLResponse)?.statusCode
        }
        #expect(try await status([TransferHTTPHeaders.auth: token]) == 403)
        #expect(try await status([:]) == 403)
        #expect(try await status([TransferHTTPHeaders.proof: UploadProof.make(token: token, headers: headers, bytes: 5)]) == 200)
        // Copied from the network, for something else.
        let copied = UploadProof.make(token: token, headers: headers, bytes: 5)
        headers[TransferHTTPHeaders.transferID] = "t2"
        #expect(try await status([TransferHTTPHeaders.proof: copied]) == 403)
    }

    /// Kept ones are from before there was a port in them.
    @Test func aPassFromAnEarlierVersionStillDecodes() throws {
        let pass = try JSONDecoder().decode(UploadPass.self, from: Data(#"{"token":"a","serverKey":"b"}"#.utf8))
        #expect(pass.plainPort == nil)
        let endpoint = try JSONDecoder().decode(PeerEndpoint.self, from: Data(#"{"host":"10.0.0.2","port":5000}"#.utf8))
        #expect(endpoint.baseURL?.scheme == "https")
    }
}
