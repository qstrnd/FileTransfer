@testable import CoreNetworking
import Foundation
import Testing

struct LocalAddressTests {
    @Test func prefersWifiThenHotspotAndNeverCellularOrVPN() {
        let cellular = LocalAddress(interface: "pdp_ip0", host: "10.1.1.1")
        let vpn = LocalAddress(interface: "utun3", host: "10.8.0.2")
        let hotspot = LocalAddress(interface: "bridge100", host: "172.20.10.1")
        let wifi = LocalAddress(interface: "en0", host: "192.168.1.24")
        let unassigned = LocalAddress(interface: "en0", host: "169.254.3.4")
        #expect(LocalAddress.reachable(from: [cellular, vpn, hotspot, wifi]) == wifi)
        #expect(LocalAddress.reachable(from: [cellular, vpn, hotspot, unassigned]) == hotspot)
        #expect(LocalAddress.reachable(from: [cellular, vpn, unassigned]) == nil)
    }
}
