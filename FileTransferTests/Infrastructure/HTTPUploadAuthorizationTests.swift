import CryptoKit
import Foundation
import Network
import Testing
@testable import FileTransfer

/// End-to-end over loopback: a real NWListener + HTTPConnectionHandler and a
/// real HTTP PUT, proving that uploads without the peer's token are refused.
@Suite(.serialized)
struct HTTPUploadAuthorizationTests {

    /// Minimal loopback server: one HTTPConnectionHandler per connection.
    private final class LoopbackServer: @unchecked Sendable {
        let listener: NWListener
        let queue = DispatchQueue(label: "test.http")
        private var handlers: [HTTPConnectionHandler] = []

        init(authorizer: any UploadAuthorizing) throws {
            listener = try NWListener(using: .tcp)
            let ledger = TransferReceptionLedger()
            listener.newConnectionHandler = { [unowned self] connection in
                let handler = HTTPConnectionHandler(
                    connection: connection, queue: queue, ledger: ledger, authorizer: authorizer,
                    onBodyStart: { _, _, _, _ in },
                    onFinish: { _, outcome in
                        if case .delivered(_, _, let url) = outcome {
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

    private func put(port: UInt16, sender: UUID, token: String?) async throws -> Int {
        let body = Data("hello".utf8)
        let digest = SHA256.hash(data: body).map { String(format: "%02x", $0) }.joined()
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/v1/transfer")!)
        request.httpMethod = "PUT"
        let info = IncomingTransferItemInfo(transferID: "t1", index: 0, total: 1,
                                            payload: .file, kind: .regular,
                                            fileName: "hello.txt", fileExtension: "txt")
        var headers = TransferHTTPHeaders.encode(
            item: info, sender: .init(deviceID: sender, displayName: "Fox"), sha256Hex: digest)
        if let token { headers[TransferHTTPHeaders.auth] = token }
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        let (_, response) = try await URLSession.shared.upload(for: request, from: body)
        return (response as? HTTPURLResponse)?.statusCode ?? -1
    }

    @Test func uploadWithoutTokenIsForbidden() async throws {
        let auth = UploadTokenAuthorizer()
        let server = try LoopbackServer(authorizer: auth)
        let port = try await server.start()
        defer { server.listener.cancel() }
        #expect(try await put(port: port, sender: UUID(), token: nil) == 403)
    }

    @Test func uploadWithAnotherPeersTokenIsForbidden() async throws {
        let auth = UploadTokenAuthorizer()
        let token = auth.issueToken(for: UUID())
        let server = try LoopbackServer(authorizer: auth)
        let port = try await server.start()
        defer { server.listener.cancel() }
        #expect(try await put(port: port, sender: UUID(), token: token) == 403)
    }

    @Test func uploadWithIssuedTokenIsAccepted() async throws {
        let auth = UploadTokenAuthorizer()
        let peer = UUID()
        let token = auth.issueToken(for: peer)
        let server = try LoopbackServer(authorizer: auth)
        let port = try await server.start()
        defer { server.listener.cancel() }
        #expect(try await put(port: port, sender: peer, token: token) == 200)
    }
}
