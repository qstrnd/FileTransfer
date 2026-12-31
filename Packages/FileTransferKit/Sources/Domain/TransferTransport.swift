import Foundation

/// A peer's resolved HTTP upload endpoint on the local network.
public nonisolated struct PeerEndpoint: Codable, Sendable, Equatable {
    public let host: String
    public let port: UInt16
    /// Set when what's sent there isn't encrypted. Optional so that kept ones
    /// still decode.
    private let isPlain: Bool?
    public var isEncrypted: Bool { isPlain != true }

    public init(host: String, port: UInt16, isEncrypted: Bool = true) {
        isPlain = isEncrypted ? nil : true
        self.host = host
        self.port = port
    }

    /// Base URL for upload requests. IPv6 hosts are bracketed; link-local
    /// zone IDs (`%en0`) are percent-encoded as URLs require.
    public var baseURL: URL? {
        let urlHost: String
        if host.contains(":") {
            let escapedZone = host.replacingOccurrences(of: "%", with: "%25")
            urlHost = "[\(escapedZone)]"
        } else {
            // An IPv4 address can come with a zone too, which a URL can't carry
            // and the address doesn't need.
            urlHost = String(host.prefix { $0 != "%" })
        }
        return URL(string: "\(isEncrypted ? "https" : "http")://\(urlHost):\(port)")
    }
}

/// What kind of payload a transport decision is being made for.
public nonisolated enum TransferPayloadKind: Sendable {
    case media, file, text, contact, control
}

/// The route chosen for a payload.
public nonisolated enum TransferTransport: Sendable, Equatable {
    case http(PeerEndpoint)
    /// Over the connection to the peer itself.
    case direct
}
