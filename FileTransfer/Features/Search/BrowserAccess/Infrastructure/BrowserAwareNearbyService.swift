import Foundation

/// Sends to nearby devices as before, and to browser visitors through the web
/// page. The rest of the app sees one kind of peer and doesn't choose.
@MainActor
final class BrowserAwareNearbyService: NearbySessionService {
    private let nearby: any NearbySessionService
    private let browser: any BrowserAccessGate

    init(nearby: any NearbySessionService, browser: any BrowserAccessGate) {
        self.nearby = nearby
        self.browser = browser
    }

    var delegate: (any NearbySessionServiceDelegate)? {
        get { nearby.delegate }
        set { nearby.delegate = newValue }
    }

    var isReceiving: Bool { nearby.isReceiving }

    func start(displayName: String, deviceID: UUID) {
        nearby.start(displayName: displayName, deviceID: deviceID)
        browser.resume(hostName: displayName)
    }

    func stop() {
        nearby.stop()
        browser.suspend()
    }

    func disconnect(from peer: Peer) {
        if let visitor = browser.visitor(for: peer) { browser.remove(visitor) } else { nearby.disconnect(from: peer) }
    }

    func send(text: String, to peer: Peer) {
        if let visitor = browser.visitor(for: peer) { browser.share(text: text, with: visitor) } else { nearby.send(text: text, to: peer) }
    }

    func sendMedia(
        _ files: [MediaFileToSend], to peer: Peer,
        onItemCompleted: @escaping @MainActor (Result<Void, TransferSendError>) -> Void
    ) -> [Progress] {
        guard let visitor = browser.visitor(for: peer) else {
            return nearby.sendMedia(files, to: peer, onItemCompleted: onItemCompleted)
        }
        // A browser can't play a Live Photo: it gets the photo, and the
        // video half counts as delivered.
        let shown = files.filter { $0.kind != .livePhotoVideo }
        let progresses = browser.share(shown.map { file in
            let ext = file.url.pathExtension.lowercased()
            let base = file.suggestedName ?? "IMG_\(file.logicalIndex + 1)"
            return BrowserUploadedFile(url: file.url, name: ext.isEmpty ? base : "\(base).\(ext)")
        }, asPhotos: true, with: visitor, onCompleted: onItemCompleted)
        if !progresses.isEmpty {
            for _ in 0..<(files.count - shown.count) { Task { onItemCompleted(.success(())) } }
        }
        return progresses
    }

    func sendFiles(
        _ files: [FileToSend], to peer: Peer,
        onItemCompleted: @escaping @MainActor (Result<Void, TransferSendError>) -> Void
    ) -> [Progress] {
        guard let visitor = browser.visitor(for: peer) else {
            return nearby.sendFiles(files, to: peer, onItemCompleted: onItemCompleted)
        }
        return browser.share(files.map { BrowserUploadedFile(url: $0.url, name: $0.name) },
                             asPhotos: false, with: visitor, onCompleted: onItemCompleted)
    }

    func sendPing(to peer: Peer) {
        // The page reports in by itself; the server notices when it stops.
        if browser.visitor(for: peer) != nil { nearby.delegate?.didReceivePong(from: peer) } else { nearby.sendPing(to: peer) }
    }

    func resumeSends(
        to peer: Peer, onItemCompleted: @escaping @MainActor (Result<Void, TransferSendError>) -> Void
    ) -> [Progress] { nearby.resumeSends(to: peer, onItemCompleted: onItemCompleted) }
    func setAside(transferID: String) -> Bool { nearby.setAside(transferID: transferID) }
    func setInBackground(_ isInBackground: Bool) { nearby.setInBackground(isInBackground) }
    func connect(to peer: Peer, isReconnect: Bool) { nearby.connect(to: peer, isReconnect: isReconnect) }
    func cancelConnection(to peer: Peer) { nearby.cancelConnection(to: peer) }
    func sendContact(data: Data, to peer: Peer) { nearby.sendContact(data: data, to: peer) }
    func sendPong(to peer: Peer) { nearby.sendPong(to: peer) }
    func acceptInvitation(from peer: Peer) { nearby.acceptInvitation(from: peer) }
    func declineInvitation(from peer: Peer) { nearby.declineInvitation(from: peer) }
    func refreshDiscovery() { nearby.refreshDiscovery() }
}
