@testable import CoreNetworking
import CryptoKit
@testable import DataExchange
@testable import Domain
@testable import FileTransfer
import Foundation
import Network
import Testing
@testable import TransferFeature

/// End-to-end over loopback: a real HTTPS server and the app's own upload client,
/// proving who gets to upload and that nothing is sent to the wrong server.
@MainActor
@Suite(.serialized)
struct HTTPUploadAuthorizationTests {

    /// Minimal loopback server: one HTTPConnectionHandler per connection.
    private final class LoopbackServer: @unchecked Sendable {
        let listener: NWListener
        let queue = DispatchQueue(label: "test.http")
        private var handlers: [HTTPConnectionHandler] = []
        /// Both on `queue`.
        private(set) var connections = 0
        private(set) var delivered: [String] = []

        init(authorizer: any UploadAuthorizing, certificate: DeviceCertificate) throws {
            listener = try NWListener(using: HTTPFileTransferServer.parameters(certificate))
            let store = PartialTransferStore(folder: .temporaryDirectory.appending(path: UUID().uuidString))
            listener.newConnectionHandler = { [unowned self] connection in
                connections += 1
                let handler = HTTPConnectionHandler(
                    connection: ServerUploadConnection(connection), queue: queue, store: store, authorizer: authorizer,
                    onBodyStart: { _, _, _, _ in },
                    onNext: { [unowned self] in handlers.append($0) },
                    onFinish: { [unowned self] _, outcome in
                        if case .delivered(let item, _, let url) = outcome {
                            delivered.append(item.fileName ?? "")
                            try? FileManager.default.removeItem(at: url)
                        }
                    })
                handlers.append(handler) // keep alive; runs on `queue`
                handler.start()
            }
        }

        func start() async throws -> UInt16 {
            let ready = AsyncStream<UInt16> { continuation in
                listener.stateUpdateHandler = { [listener] state in
                    if case .ready = state, let port = listener.port?.rawValue {
                        continuation.yield(port)
                        continuation.finish()
                    }
                }
            }
            listener.start(queue: queue)
            for await port in ready { return port }
            throw CancellationError()
        }
    }

    private final class Outcomes: FileUploadEvents {
        var continuation: CheckedContinuation<FileUploadOutcome, Never>?
        func uploadProgressed(itemKey: String, sentBytes: Int64, totalBytes: Int64) {}
        func uploadFinished(itemKey: String, outcome: FileUploadOutcome) { continuation?.resume(returning: outcome) }
    }

    private let certificate = DeviceCertificate(key: P256.Signing.PrivateKey(), name: "Test")!
    private let auth = UploadTokenAuthorizer()
    private let peer = UUID()

    /// Uploads a small file and returns how it ended.
    private func upload(token: String?, serverKey: String? = nil) async throws -> FileUploadOutcome {
        let server = try LoopbackServer(authorizer: auth, certificate: certificate)
        let port = try await server.start()
        defer { server.listener.cancel() }

        let body = Data("hello".utf8)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).txt")
        try body.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let info = IncomingTransferItemInfo(transferID: "t1", index: 0, total: 1,
                                            payload: .file, kind: .regular,
                                            fileName: "hello.txt", fileExtension: "txt")
        var headers = TransferHTTPHeaders.encode(
            item: info, senderID: peer,
            sha256Hex: SHA256.hash(data: body).map { String(format: "%02x", $0) }.joined())
        if let token { headers[TransferHTTPHeaders.auth] = token }

        let client = BackgroundURLSessionUploadClient(configuration: .ephemeral)
        let outcomes = Outcomes()
        client.events = outcomes
        return await withCheckedContinuation { continuation in
            outcomes.continuation = continuation
            client.upload(FileUploadRequest(
                endpoint: PeerEndpoint(host: "127.0.0.1", port: port), serverKey: serverKey ?? certificate.fingerprint,
                fileURL: file, headers: headers, itemKey: "t1/0/regular", expectedBytes: Int64(body.count)))
        }
    }

    @Test func uploadWithoutTokenIsForbidden() async throws {
        #expect(try await upload(token: nil) == .rejected(status: 403))
    }

    @Test func uploadWithAnotherPeersTokenIsForbidden() async throws {
        #expect(try await upload(token: auth.issueToken(for: UUID(), name: "🦊 Fox")) == .rejected(status: 403))
    }

    @Test func uploadWithIssuedTokenIsAccepted() async throws {
        #expect(try await upload(token: auth.issueToken(for: peer, name: "🦊 Fox")) == .delivered)
    }

    /// Someone else answering at the peer's address gets neither file nor token,
    /// and the failure is one that falls back to the direct connection.
    @Test func nothingIsSentToAServerWithAnotherKey() async throws {
        let outcome = try await upload(token: auth.issueToken(for: peer, name: "🦊 Fox"), serverKey: "another key")
        guard case .transport = outcome else { Issue.record("got \(outcome)"); return }
        #expect(TransferRetryPolicy().decision(outcome: outcome, attempt: 3) == .changeRoute)
    }

    /// A new TLS connection for each would take longer than most photos.
    @Test func filesFollowEachOtherOnOneConnection() async throws {
        let server = try LoopbackServer(authorizer: auth, certificate: certificate)
        let port = try await server.start()
        defer { server.listener.cancel() }
        let client = BackgroundURLSessionUploadClient(configuration: .ephemeral)
        let outcomes = Outcomes()
        client.events = outcomes
        let token = auth.issueToken(for: peer, name: "🦊 Fox")
        for index in 0..<5 {
            let body = Data("hello \(index)".utf8)
            let file = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).txt")
            try body.write(to: file)
            defer { try? FileManager.default.removeItem(at: file) }
            let info = IncomingTransferItemInfo(
                transferID: "t2", index: index, total: 5, payload: .file, kind: .regular,
                fileName: "\(index).txt", fileExtension: "txt")
            var headers = TransferHTTPHeaders.encode(
                item: info, senderID: peer,
                sha256Hex: SHA256.hash(data: body).map { String(format: "%02x", $0) }.joined())
            headers[TransferHTTPHeaders.auth] = token
            let outcome = await withCheckedContinuation { continuation in
                outcomes.continuation = continuation
                _ = client.upload(FileUploadRequest(
                    endpoint: PeerEndpoint(host: "127.0.0.1", port: port), serverKey: certificate.fingerprint,
                    fileURL: file, headers: headers, itemKey: "t2/\(index)/regular", expectedBytes: Int64(body.count)))
            }
            #expect(outcome == .delivered)
        }
        let (connections, delivered) = server.queue.sync { (server.connections, server.delivered) }
        // Usually 1. URLSession opens another when it hears of an answer before
        // it has put the connection back, which happens on a busy machine.
        #expect(connections < 5)
        #expect(delivered == (0..<5).map { "\($0).txt" })
    }

    @Test func aPlainConnectionIsRefused() async throws {
        let server = try LoopbackServer(authorizer: auth, certificate: certificate)
        let port = try await server.start()
        defer { server.listener.cancel() }
        // The server never answers it, so there's nothing to gain from waiting longer.
        let request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/v1/transfer")!, timeoutInterval: 2)
        await #expect(throws: URLError.self) { _ = try await URLSession.shared.data(for: request) }
    }
}
