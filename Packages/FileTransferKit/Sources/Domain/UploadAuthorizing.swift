import Foundation

/// What it takes to upload to one peer.
public nonisolated struct UploadPass: Codable, Sendable, Equatable {
    /// Proves to the peer's server that this device may upload.
    public let token: String
    /// Proves to this device that the server is the peer's: the fingerprint of
    /// the key the peer proved on its connection.
    public let serverKey: String
    /// See `PeerAbility.lateChecksum`. Optional so that kept ones still decode.
    public var takesLateChecksum: Bool?
    /// Where the peer also takes files without encryption. Nil when it wants
    /// them encrypted, or is of a version that always does.
    public var plainPort: UInt16?

    public init(token: String, serverKey: String, takesLateChecksum: Bool? = nil, plainPort: UInt16? = nil) {
        self.plainPort = plainPort
        self.takesLateChecksum = takesLateChecksum
        self.token = token
        self.serverKey = serverKey
    }
}

/// Per-peer secrets that authorize HTTP uploads.
///
/// The HTTP data plane listens on the local network, so anyone on the same
/// Wi-Fi can reach it. Only peers holding a token issued over an established
/// (user-accepted, encrypted) connection may upload: each side issues a
/// fresh token when the session connects and sends it to the peer over that
/// session; the peer presents it on every upload. Tokens die with the session.
public nonisolated protocol UploadAuthorizing: Sendable {
    /// Creates (or replaces) the secret `peerDeviceID` must present to upload here.
    /// - Parameter name: the device's, for showing what it uploads.
    func issueToken(for peerDeviceID: UUID, name: String) -> String
    func rename(_ peerDeviceID: UUID, to name: String)
    /// The name of a device that holds a token.
    func name(of peerDeviceID: UUID) -> String?
    /// Remembers what this device needs for uploading to `peerDeviceID`.
    func storeOutboundPass(_ pass: UploadPass, for peerDeviceID: UUID)
    func outboundPass(for peerDeviceID: UUID) -> UploadPass?
    /// True only for the exact token most recently issued to `peerDeviceID`.
    func isAuthorized(token: String?, from peerDeviceID: UUID) -> Bool
    /// What's left of that token for checking an `UploadProof`.
    func tokenDigest(for peerDeviceID: UUID) -> String?
    /// Forgets both directions for one peer (session ended).
    func revoke(peerDeviceID: UUID)
    func revokeAll()
}
