import CoreNetworking
import Domain
import Foundation
import Network
import Security

/// Reading and writing on a QUIC connection between two devices: length-framed
/// `PeerMessage`s, and files. Knows nothing about who may do what; see
/// `NetworkNearbyService` for that.
///
/// Every connection has one control stream, opened by the device that asked,
/// where messages keep their order. Each file gets a stream of its own, so a
/// large one never holds up a text.
nonisolated enum PeerChannel {
    typealias Connection = NetworkConnection<QUIC>
    typealias Stream = QUIC.Stream<QUICStream>

    enum Failure: Error { case tooLong, closedEarly, unexpectedAnswer, noKey }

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

    /// The key the other side proved. Only valid once something was received.
    static func keyFingerprint(of connection: Connection) throws -> String {
        var fingerprint: String?
        sec_protocol_metadata_access_peer_certificate_chain(connection.securityProtocolMetadata) { certificate in
            // The first one is the device's own; there are no others.
            guard fingerprint == nil else { return }
            fingerprint = DeviceCertificate.fingerprint(of: sec_certificate_copy_ref(certificate).takeRetainedValue())
        }
        guard let fingerprint else { throw Failure.noKey }
        return fingerprint
    }

    // MARK: - Messages

    static func send(_ message: PeerMessage, on stream: Stream) async throws {
        guard let data = message.framed() else { throw Failure.tooLong }
        try await stream.send(data)
    }

    /// The next message, or nil for one this version doesn't know.
    /// - Parameter limit: asked once the message's length is known.
    static func receive(on stream: Stream, limit: @Sendable () async -> Int) async throws -> PeerMessage? {
        let length = PeerMessage.length(fromPrefix: try await exactly(4, on: stream))
        guard length <= (await limit()) else { throw Failure.tooLong }
        return PeerMessage(body: try await exactly(length, on: stream))
    }

    private static func exactly(_ count: Int, on stream: Stream) async throws -> Data {
        guard count > 0 else { return Data() }
        let data = try await stream.receive(exactly: count).content
        // A stream that ends hands over what it has.
        guard data.count == count else { throw Failure.closedEarly }
        return data
    }

    // MARK: - Files

    /// Sends one file on a stream of its own and returns once the other side
    /// has stored all of it.
    @concurrent static func send(
        _ url: URL, header: PeerFileHeader, over connection: Connection, onSent: @MainActor (Int64) -> Void
    ) async throws {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let stream = try await connection.openStream()
        try await send(.file(header), on: stream)
        var sent: Int64 = 0
        while sent < header.bytes {
            try Task.checkCancellation()
            let wanted = Int(min(Int64(chunk), header.bytes - sent))
            guard let data = try file.read(upToCount: wanted), !data.isEmpty else { throw Failure.closedEarly }
            try await stream.send(data)
            sent += Int64(data.count)
            await onSent(sent)
        }
        guard try await receive(on: stream, limit: { PeerMessage.maxBytesBeforeAccepting }) == .fileStored else {
            throw Failure.unexpectedAnswer
        }
    }

    /// Stores the bytes that follow a file header at `url`. Leaves nothing
    /// behind when they don't all arrive.
    @concurrent static func store(
        _ bytes: Int64, from stream: Stream, at url: URL, claim: StorageRoom.Claim, onReceived: @MainActor (Int64) -> Void
    ) async throws {
        do {
            guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
            let file = try FileHandle(forWritingTo: url)
            defer { try? file.close() }
            var received: Int64 = 0
            var pace = ReportPace()
            while received < bytes {
                try Task.checkCancellation()
                let most = Int(min(Int64(chunk), bytes - received))
                let data = try await stream.receive(atLeast: 1, atMost: most).content
                guard !data.isEmpty else { throw Failure.closedEarly }
                try file.write(contentsOf: data)
                claim.wrote(Int64(data.count))
                received += Int64(data.count)
                if pace.isDue() { await onReceived(received) }
            }
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }
}
