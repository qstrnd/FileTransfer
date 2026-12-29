import CryptoKit
import Domain
import Foundation

/// In-memory `UploadAuthorizing`. Tokens are 256-bit random values, never
/// persisted, and compared in constant time. Thread-safe: the HTTP server
/// validates on connection queues while tokens are issued on the main actor.
public nonisolated final class UploadTokenAuthorizer: UploadAuthorizing, @unchecked Sendable {
    /// One authorizer for the whole transfer stack, so the side that issues
    /// tokens and the HTTP side that checks them agree.
    public static let shared = UploadTokenAuthorizer()

    private let lock = NSLock()
    private var inbound: [UUID: String] = [:]
    private var names: [UUID: String] = [:]
    private var outbound: [UUID: UploadPass] = [:]

    public init() {}

    public func issueToken(for peerDeviceID: UUID, name: String) -> String {
        let token = SymmetricKey(size: .bits256).withUnsafeBytes { bytes in
            bytes.map { String(format: "%02x", $0) }.joined()
        }
        lock.withLock {
            inbound[peerDeviceID] = token
            names[peerDeviceID] = name
        }
        return token
    }

    public func rename(_ peerDeviceID: UUID, to name: String) {
        lock.withLock { if names[peerDeviceID] != nil { names[peerDeviceID] = name } }
    }

    public func name(of peerDeviceID: UUID) -> String? { lock.withLock { names[peerDeviceID] } }

    public func storeOutboundPass(_ pass: UploadPass, for peerDeviceID: UUID) {
        lock.withLock { outbound[peerDeviceID] = pass }
    }

    public func outboundPass(for peerDeviceID: UUID) -> UploadPass? {
        lock.withLock { outbound[peerDeviceID] }
    }

    public func isAuthorized(token: String?, from peerDeviceID: UUID) -> Bool {
        guard let token, let expected = lock.withLock({ inbound[peerDeviceID] }) else { return false }
        return Self.constantTimeEquals(token, expected)
    }

    public func tokenDigest(for peerDeviceID: UUID) -> String? {
        lock.withLock { inbound[peerDeviceID] }.map(UploadProof.digest)
    }

    public func revoke(peerDeviceID: UUID) {
        lock.withLock {
            inbound.removeValue(forKey: peerDeviceID)
            names.removeValue(forKey: peerDeviceID)
            outbound.removeValue(forKey: peerDeviceID)
        }
    }

    public func revokeAll() {
        lock.withLock {
            inbound.removeAll()
            names.removeAll()
            outbound.removeAll()
        }
    }

    private static func constantTimeEquals(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        guard x.count == y.count else { return false }
        var diff: UInt8 = 0
        for i in x.indices { diff |= x[i] ^ y[i] }
        return diff == 0
    }
}
