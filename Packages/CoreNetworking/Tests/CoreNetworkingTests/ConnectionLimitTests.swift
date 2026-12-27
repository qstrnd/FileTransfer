import CoreNetworking
import Network
import Testing

struct ConnectionLimitTests {
    // `#expect` can't call something that changes the value.
    private func expect(_ taken: Bool, _ wanted: Bool, at place: SourceLocation = #_sourceLocation) {
        #expect(taken == wanted, sourceLocation: place)
    }

    @Test func countsAltogetherAndPerAddress() {
        var limit = ConnectionLimit(total: 3, perHost: 2)
        let fox = NWEndpoint.hostPort(host: "192.0.2.1", port: 1), foxAgain = NWEndpoint.hostPort(host: "192.0.2.1", port: 2)
        let owl = NWEndpoint.hostPort(host: "192.0.2.2", port: 1), cat = NWEndpoint.hostPort(host: "192.0.2.3", port: 1)
        expect(limit.add(fox), true)
        expect(limit.add(foxAgain), true)
        expect(limit.add(fox), false)
        expect(limit.add(owl), true)
        expect(limit.add(cat), false)
        limit.remove(fox)
        expect(limit.add(cat), true)
    }
}
