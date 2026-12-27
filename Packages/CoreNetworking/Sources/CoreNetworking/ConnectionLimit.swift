import Network

/// How many connections a server keeps open, altogether and to one address.
/// Without a limit, one device could use up what the app may have.
public nonisolated struct ConnectionLimit: Sendable {
    private let total: Int
    private let perHost: Int
    private var open: [String: Int] = [:]

    public init(total: Int, perHost: Int) { (self.total, self.perHost) = (total, perHost) }

    /// False when the connection has to be refused.
    public mutating func add(_ endpoint: NWEndpoint?) -> Bool {
        let host = Self.host(endpoint)
        guard open.values.reduce(0, +) < total, open[host, default: 0] < perHost else { return false }
        open[host, default: 0] += 1
        return true
    }

    public mutating func remove(_ endpoint: NWEndpoint?) {
        let host = Self.host(endpoint)
        open[host] = open[host].flatMap { $0 > 1 ? $0 - 1 : nil }
    }

    private static func host(_ endpoint: NWEndpoint?) -> String {
        guard case .hostPort(let host, _) = endpoint else { return "" }
        return "\(host)"
    }
}
