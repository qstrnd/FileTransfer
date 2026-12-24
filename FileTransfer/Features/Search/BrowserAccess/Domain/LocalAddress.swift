import Foundation

/// One IPv4 address of this device.
nonisolated struct LocalAddress: Equatable, Sendable {
    let interface: String
    let host: String

    /// The address other devices can reach: Wi-Fi first, then this device's
    /// own hotspot, then a cable. Never cellular (pdp_ip) or a VPN (utun).
    static func reachable(from addresses: [LocalAddress]) -> LocalAddress? {
        let usable = addresses.filter { !$0.host.hasPrefix("169.254.") && !$0.host.hasPrefix("127.") }
        return usable.first { $0.interface == "en0" }
            ?? usable.first { $0.interface.hasPrefix("bridge") }
            ?? usable.first { $0.interface.hasPrefix("en") }
    }
}
