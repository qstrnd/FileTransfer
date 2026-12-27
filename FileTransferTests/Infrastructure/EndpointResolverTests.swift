@testable import CoreNetworking
@testable import DataExchange
@testable import Domain
import Foundation
import Network
import Testing

@MainActor
struct EndpointResolverTests {
    /// A server that's announced but out of reach never says so. A transfer
    /// that waited for it would never try the other way.
    @Test func aServerThatNeverAnswers_isGivenUp() async {
        let resolver = BonjourPeerEndpointResolver(probeTime: .milliseconds(100)), owl = UUID()
        defer { resolver.stop() }
        resolver.browseResultsChanged([.service(
            name: DeviceAnnouncement(of: owl).instance, type: HTTPFileTransferServer.bonjourServiceType, domain: "local.", interface: nil)])
        #expect(await resolver.resolveEndpoint(for: owl) == nil)
        // Also when asked once more.
        #expect(await resolver.resolveEndpoint(for: owl) == nil)
    }
}
