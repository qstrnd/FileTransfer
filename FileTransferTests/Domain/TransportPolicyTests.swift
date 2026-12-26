@testable import Domain
@testable import FileTransfer
import Foundation
import Testing

struct TransportPolicyTests {

    private let endpoint = PeerEndpoint(host: "192.168.1.10", port: 54321)
    private let policy = DefaultTransportPolicy()

    @Test func media_withEndpoint_prefersHTTP() {
        #expect(policy.transport(payload: .media, totalBytes: 1_000_000, endpoint: endpoint) == .http(endpoint))
    }

    @Test func file_withEndpoint_prefersHTTP() {
        #expect(policy.transport(payload: .file, totalBytes: 1_000, endpoint: endpoint) == .http(endpoint))
    }

    @Test func media_withoutEndpoint_fallsBackToDirect() {
        #expect(policy.transport(payload: .media, totalBytes: 1_000_000, endpoint: nil) == .direct)
    }

    @Test func controlPayloads_alwaysDirect_evenWithEndpoint() {
        #expect(policy.transport(payload: .text, totalBytes: 10, endpoint: endpoint) == .direct)
        #expect(policy.transport(payload: .contact, totalBytes: 10_000, endpoint: endpoint) == .direct)
        #expect(policy.transport(payload: .control, totalBytes: 3, endpoint: endpoint) == .direct)
    }

    @Test func minimumBytesThreshold_routesSmallPayloadsToDirect() {
        let thresholdPolicy = DefaultTransportPolicy(httpMinimumBytes: 1_000_000)
        #expect(thresholdPolicy.transport(payload: .media, totalBytes: 999_999, endpoint: endpoint) == .direct)
        #expect(thresholdPolicy.transport(payload: .media, totalBytes: 1_000_000, endpoint: endpoint) == .http(endpoint))
    }
}

struct PeerEndpointTests {

    @Test func ipv4BaseURL() {
        let url = PeerEndpoint(host: "192.168.1.10", port: 8080).baseURL
        #expect(url?.absoluteString == "https://192.168.1.10:8080")
    }

    @Test func ipv6BaseURL_isBracketed() {
        let url = PeerEndpoint(host: "fe80::1c2a:3bff:fe4d:5e6f", port: 8080).baseURL
        #expect(url?.absoluteString == "https://[fe80::1c2a:3bff:fe4d:5e6f]:8080")
    }

    @Test func ipv6WithZone_escapesPercent() {
        let url = PeerEndpoint(host: "fe80::1%en0", port: 443).baseURL
        #expect(url?.absoluteString == "https://[fe80::1%25en0]:443")
    }

    /// Without this no upload over such an address ever starts.
    @Test func ipv4WithZone_dropsTheZone() {
        #expect(PeerEndpoint(host: "192.168.1.10%en0", port: 8080).baseURL?.absoluteString == "https://192.168.1.10:8080")
    }

    @Test func uploadURLComposition() {
        let base = PeerEndpoint(host: "10.0.0.2", port: 5000).baseURL
        let full = base.flatMap { URL(string: "/v1/transfer", relativeTo: $0) }
        #expect(full?.absoluteString == "https://10.0.0.2:5000/v1/transfer")
    }
}
