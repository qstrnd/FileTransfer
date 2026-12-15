import Foundation

/// Per-peer secrets that authorize HTTP uploads.
///
/// The HTTP data plane listens on the local network, so anyone on the same
/// Wi-Fi can reach it. Only peers holding a token issued over an established
/// (user-accepted, encrypted) Multipeer session may upload: each side issues a
/// fresh token when the session connects and sends it to the peer over that
/// session; the peer presents it on every upload. Tokens die with the session.
nonisolated protocol UploadAuthorizing: Sendable {
    /// Creates (or replaces) the secret `peerDeviceID` must present to upload here.
    func issueToken(for peerDeviceID: UUID) -> String
    /// Remembers the secret this device must present when uploading to `peerDeviceID`.
    func storeOutboundToken(_ token: String, for peerDeviceID: UUID)
    func outboundToken(for peerDeviceID: UUID) -> String?
    /// True only for the exact token most recently issued to `peerDeviceID`.
    func isAuthorized(token: String?, from peerDeviceID: UUID) -> Bool
    /// Forgets both directions for one peer (session ended).
    func revoke(peerDeviceID: UUID)
    func revokeAll()
}
