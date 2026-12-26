import Foundation

/// Decides which transport carries a payload to a peer. Pure — all inputs are
/// passed in, so decisions are deterministic and unit-testable.
public nonisolated protocol TransportPolicy: Sendable {
    func transport(payload: TransferPayloadKind, totalBytes: Int64, endpoint: PeerEndpoint?) -> TransferTransport
}

/// Default rules:
/// - `text`/`contact`/`control` always use the connection itself. (The facade doesn't even consult
///   the policy for them; the case exists so the decision table is complete.)
/// - `media`/`file` prefer HTTP when the peer's endpoint is resolved and the
///   payload meets `httpMinimumBytes`; otherwise the connection.
///
/// A nil endpoint funnels every HTTP precondition through one gate: peer has
/// no deviceID (legacy build), Bonjour hasn't resolved yet, or the service
/// disappeared from the network.
public nonisolated struct DefaultTransportPolicy: TransportPolicy {
    /// Bulk payloads below this use the connection even when HTTP is available —
    /// connection setup would dominate for tiny payloads. 0 = always HTTP.
    var httpMinimumBytes: Int64 = 0

    public init(httpMinimumBytes: Int64 = 0) {
        self.httpMinimumBytes = httpMinimumBytes
    }

    public func transport(payload: TransferPayloadKind, totalBytes: Int64, endpoint: PeerEndpoint?) -> TransferTransport {
        switch payload {
        case .text, .contact, .control:
            return .direct
        case .media, .file:
            guard let endpoint, totalBytes >= httpMinimumBytes else { return .direct }
            return .http(endpoint)
        }
    }
}
