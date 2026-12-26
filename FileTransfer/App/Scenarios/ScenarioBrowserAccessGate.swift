#if DEBUG
import Domain
import Foundation
import Observation
import TransferFeature

/// Stands in for the web server in scenario mode: always on the same address,
/// with the visitors the script sends in. Nothing touches the network.
@Observable
final class ScenarioBrowserAccessGate: BrowserAccessGate {
    weak var events: (any BrowserAccessEvents)?
    private(set) var status: BrowserAccessStatus = .off
    private(set) var visitors: [BrowserVisitor] = []
    var upload: BrowserUpload?
    var scope: BrowserPageScope = .sharedOnly
    var staysOnUnused = false

    func join(emoji: String, name: String, browser: BrowserDescription) {
        let visitor = BrowserVisitor(id: UUID(), emoji: emoji, name: name, browser: browser)
        visitors.append(visitor)
        // As a returning one: no toast, which would be gone or not by the
        // time a screenshot is taken.
        events?.visitorJoined(visitor, isReturning: true)
    }

    func turnOn() {
        guard status.isOff else { return }
        status = .on(BrowserAccessAddress(host: "192.168.1.24", port: 8080, code: "4827", linkToken: "k7m2p9x4c6w3h8n5"))
    }

    func turnOff() {
        status = .off
        visitors.forEach(remove)
    }

    func remove(_ visitor: BrowserVisitor) {
        visitors.removeAll { $0.id == visitor.id }
        events?.visitorLeft(visitor)
    }

    func yieldName(_ name: String) {}
    func refreshAddress() {}
    func resume(hostName: String) {}
    func suspend() {}
    func share(text: String, with visitor: BrowserVisitor) {}
    func share(
        _ files: [BrowserUploadedFile], asPhotos: Bool, with visitor: BrowserVisitor,
        onCompleted: @escaping @MainActor (Result<Void, TransferSendError>) -> Void
    ) -> [Progress] { [] }
}
#endif
