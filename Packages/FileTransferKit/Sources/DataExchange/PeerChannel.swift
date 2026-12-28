import CoreNetworking
import Domain
import Foundation
import Network
import Security

/// Reading and writing on a QUIC connection between two devices: length-framed
/// `PeerMessage`s, and uploads. Knows nothing about who may do what; see
/// `NetworkNearbyService` for that.
///
/// Every connection has one control stream, opened by the device that asked,
/// where messages keep their order. Each file gets a stream of its own, so a
/// large one never holds up a text.
nonisolated enum PeerChannel {
    typealias Connection = NetworkConnection<QUIC>
    typealias Stream = QUIC.Stream<QUICStream>

    enum Failure: Error { case tooLong, closedEarly, noKey }

    private static let chunk = 1 << 20

    /// QUIC with both sides showing their certificate. Any certificate is let
    /// through here: refusing one during the handshake makes the system retry
    /// on every interface without reporting it. The key is checked right after,
    /// before anything is trusted (see `keyFingerprint(of:)`).
    static func parameters(_ certificate: DeviceCertificate) -> NWParametersBuilder<QUIC> {
        // SecIdentity is a valid argument by construction.
        let identity = sec_identity_create(certificate.identity)!
        return .parameters {
            QUIC(alpn: ["filetransfer/2"])
                .idleTimeout(60_000)
                .initialMaxBidirectionalStreams(64)
                .initialMaxData(16 << 20)
                .initialMaxStreamDataBidirectionalLocal(8 << 20)
                .initialMaxStreamDataBidirectionalRemote(8 << 20)
                .tls.localIdentity(identity)
                .tls.peerAuthentication(.required)
                .tls.certificateValidator { _, _ in true }
        }
        .peerToPeerIncluded(true)
        // Never reachable from the internet side of the phone.
        .prohibitedInterfaceTypes([.cellular])
    }

    /// The key the other side proved. Only valid once something was received,
    /// and the system stops the app when the connection has ended since. So
    /// it's read the moment a message that needs it arrives.
    private static func keyFingerprint(of connection: Connection) throws -> String {
        guard isReady(connection) else { throw Failure.noKey }
        var fingerprint: String?
        sec_protocol_metadata_access_peer_certificate_chain(connection.securityProtocolMetadata) { certificate in
            // The first one is the device's own; there are no others.
            guard fingerprint == nil else { return }
            fingerprint = DeviceCertificate.fingerprint(of: sec_certificate_copy_ref(certificate).takeRetainedValue())
        }
        guard let fingerprint else { throw Failure.noKey }
        return fingerprint
    }

    // MARK: - Streams

    /// Uses `stream` for as long as `work` takes. Every stream goes through
    /// here.
    ///
    /// Before iOS 26.4 the system stops the app when a stream is released
    /// after its connection ended, so there such a stream is never released. While
    /// the connection lives, letting go of a stream is what closes it.
    static func using<Result: Sendable>(
        _ stream: Stream, over connection: Connection, isolation: isolated (any Actor)? = #isolation,
        _ work: () async throws -> Result
    ) async throws -> Result {
        if #available(iOS 26.4, *) { return try await work() }
        do {
            let result = try await work()
            if Task.isCancelled || !isReady(connection) { keep(stream, unlessStillReady: connection) }
            return result
        } catch {
            keep(stream, unlessStillReady: connection)
            throw error
        }
    }

    /// A stream often hears of the end before its connection does, so which of
    /// the two ended is only clear a moment later.
    private static func keep(_ stream: Stream, unlessStillReady connection: Connection) {
        nonisolated(unsafe) let kept = Unmanaged.passRetained(stream)
        Task {
            try? await Task.sleep(for: .seconds(1))
            if isReady(connection) { kept.release() }
        }
    }

    /// Before iOS 26.4 the system also stops the app when it is itself the last
    /// to hold a connection it's cleaning up. So this device lets go last.
    static func letGo(of connection: Connection) {
        if #available(iOS 26.4, *) { return }
        Task {
            try? await Task.sleep(for: .seconds(1))
            withExtendedLifetime(connection) {}
        }
    }

    private static func isReady(_ connection: Connection) -> Bool {
        if case .ready = connection.state { true } else { false }
    }

    // MARK: - Messages

    static func send(_ message: PeerMessage, on stream: Stream, over connection: Connection) async throws {
        guard let data = message.framed() else { throw Failure.tooLong }
        try await write(data, on: stream, over: connection)
    }

    // MARK: - Bytes

    static func write(_ data: Data, on stream: Stream, over connection: Connection) async throws {
        try await cancellable(over: connection) { try await stream.send(data) }
    }

    static func read(_ count: Int, on stream: Stream, over connection: Connection) async throws -> Data {
        try await cancellable(over: connection) { try await stream.receive(atLeast: 1, atMost: count).content }
    }

    /// Everything read and written goes through here. Before iOS 26.4 the
    /// system stops the app when something on a stream is cancelled after its
    /// connection ended. There it's only cancelled while the connection lives;
    /// otherwise it fails by itself.
    private static func cancellable<Result: Sendable>(
        over connection: Connection, _ work: @escaping @Sendable () async throws -> Result
    ) async throws -> Result {
        try Task.checkCancellation()
        if #available(iOS 26.4, *) { return try await work() }
        let task = Task { try await work() }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            Task {
                // The end shows in the connection's state a moment late.
                try? await Task.sleep(for: .milliseconds(250))
                if isReady(connection) { task.cancel() }
            }
        }
    }

    struct Received: Sendable {
        /// Nil for one this version doesn't know.
        let message: PeerMessage?
        /// The key its sender proved. Only for messages that introduce someone.
        let key: String?
    }

    /// The next message. Off the main actor, so that a busy app doesn't read
    /// the key long after it.
    /// - Parameter limit: asked once the message's length is known.
    @concurrent static func receive(
        on stream: Stream, over connection: Connection, limit: @Sendable () async -> Int
    ) async throws -> Received {
        let length = PeerMessage.length(fromPrefix: try await exactly(4, on: stream, over: connection))
        guard length <= (await limit()) else { throw Failure.tooLong }
        let message = PeerMessage(body: try await exactly(length, on: stream, over: connection))
        switch message {
        case .hello, .accepted, .incompatible: return Received(message: message, key: try keyFingerprint(of: connection))
        default: return Received(message: message, key: nil)
        }
    }

    private static func exactly(_ count: Int, on stream: Stream, over connection: Connection) async throws -> Data {
        guard count > 0 else { return Data() }
        let data = try await cancellable(over: connection) { try await stream.receive(exactly: count).content }
        // A stream that ends hands over what it has.
        guard data.count == count else { throw Failure.closedEarly }
        return data
    }

    // MARK: - Uploads

    /// What the other side says to an upload or a question.
    struct Answer: Sendable {
        let status: Int
        /// By lowercase name.
        let headers: [String: String]

        /// Nil until all of it is there, or when it isn't one.
        init?(_ data: Data) {
            guard data.suffix(4) == Data("\r\n\r\n".utf8), let text = String(data: data, encoding: .utf8) else { return nil }
            let lines = text.components(separatedBy: "\r\n"), first = lines[0].split(separator: " ")
            guard first.count > 1, let status = Int(first[1]) else { return nil }
            self.status = status
            headers = Dictionary(lines.dropFirst().compactMap { line in
                guard let colon = line.firstIndex(of: ":") else { return nil }
                return (line[..<colon].lowercased(), line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces))
            }, uniquingKeysWith: { first, _ in first })
        }
    }

    private static func head(_ line: String, _ headers: [String: String]) -> Data {
        Data((["\(line) HTTP/1.1"] + headers.map { "\($0): \($1)" } + ["Connection: close", "", ""]).joined(separator: "\r\n").utf8)
    }

    /// Sends a file, or a piece of one, on a stream of its own and returns what
    /// the other side made of it. That can come before all of it is sent.
    @concurrent static func upload(
        _ request: FileUploadRequest, over connection: Connection, onSent: @escaping @MainActor @Sendable (Int64) -> Void
    ) async throws -> Answer {
        let file = try FileHandle(forReadingFrom: request.fileURL)
        defer { try? file.close() }
        let stream = try await connection.openStream()
        return try await using(stream, over: connection) {
            try await upload(request, from: file, on: stream, over: connection, onSent: onSent)
        }
    }

    private static func upload(
        _ request: FileUploadRequest, from file: FileHandle, on stream: Stream, over connection: Connection,
        onSent: @escaping @MainActor @Sendable (Int64) -> Void
    ) async throws -> Answer {
        try await send(.upload, on: stream, over: connection)
        try await write(head("PUT /v1/transfer", request.headers.merging(["Content-Length": "\(request.expectedBytes)"]) { $1 }), on: stream, over: connection)
        return try await withThrowingTaskGroup(of: Answer?.self) { group in
            group.addTask { try await answer(on: stream, over: connection) }
            group.addTask {
                var sent: Int64 = 0
                while sent < request.expectedBytes {
                    try Task.checkCancellation()
                    let wanted = Int(min(Int64(chunk), request.expectedBytes - sent))
                    guard let data = try file.read(upToCount: wanted), !data.isEmpty else { throw Failure.closedEarly }
                    // They stop listening when they don't want it, and say why.
                    do { try await write(data, on: stream, over: connection) } catch { return nil }
                    sent += Int64(data.count)
                    await onSent(sent)
                }
                return nil
            }
            defer { group.cancelAll() }
            while let result = try await group.next() {
                if let result { return result }
            }
            throw Failure.closedEarly
        }
    }

    /// Asks what the other side needs of a file.
    @concurrent static func askForMissing(_ request: FileUploadRequest, over connection: Connection) async throws -> Answer {
        let stream = try await connection.openStream()
        return try await using(stream, over: connection) {
            try await send(.upload, on: stream, over: connection)
            try await write(head(
                "GET /v1/transfer/missing", request.headers.merging([TransferHTTPHeaders.size: "\(request.expectedBytes)"]) { $1 }), on: stream, over: connection)
            return try await answer(on: stream, over: connection)
        }
    }

    private static func answer(on stream: Stream, over connection: Connection) async throws -> Answer {
        var data = Data()
        while data.count < 64 << 10 {
            let more = try await read(4 << 10, on: stream, over: connection)
            guard !more.isEmpty else { throw Failure.closedEarly }
            data += more
            if let answer = Answer(data) { return answer }
        }
        throw Failure.tooLong
    }
}
