import Domain
import Foundation

/// Sends to nearby devices as before, and to browser visitors through the web
/// page. The rest of the app sees one kind of peer and doesn't choose.
@MainActor
public final class BrowserAwareNearbyService: NearbySessionService {
    private let nearby: any NearbySessionService
    private let browser: any BrowserAccessGate

    public init(nearby: any NearbySessionService, browser: any BrowserAccessGate) {
        self.nearby = nearby
        self.browser = browser
    }

    public var delegate: (any NearbySessionServiceDelegate)? {
        get { nearby.delegate }
        set { nearby.delegate = newValue }
    }

    public var isReceiving: Bool { nearby.isReceiving }

    public func start(displayName: String) {
        nearby.start(displayName: displayName)
        browser.resume(hostName: displayName)
    }

    public func stop() {
        nearby.stop()
        browser.suspend()
    }

    public func disconnect(from peer: Peer) {
        if let visitor = browser.visitor(for: peer) { browser.remove(visitor) } else { nearby.disconnect(from: peer) }
    }

    public func forget(_ peer: Peer) { nearby.forget(peer) }

    public func send(text: String, to peer: Peer) {
        if let visitor = browser.visitor(for: peer) { browser.share(text: text, with: visitor) } else { nearby.send(text: text, to: peer) }
    }

    public func sendMedia(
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

    public func sendFiles(
        _ files: [FileToSend], to peer: Peer,
        onItemCompleted: @escaping @MainActor (Result<Void, TransferSendError>) -> Void
    ) -> [Progress] {
        guard let visitor = browser.visitor(for: peer) else {
            return nearby.sendFiles(files, to: peer, onItemCompleted: onItemCompleted)
        }
        return browser.share(files.map { BrowserUploadedFile(url: $0.url, name: $0.name) },
                             asPhotos: false, with: visitor, onCompleted: onItemCompleted)
    }

    // Not offered for a visitor: a browser has no key to compare.
    public func compareKeys(with peer: Peer) { nearby.compareKeys(with: peer) }
    public func answerComparison(_ matches: Bool, to peer: Peer) { nearby.answerComparison(matches, to: peer) }

    public func sendPing(to peer: Peer) {
        // The page reports in by itself; the server notices when it stops.
        if browser.visitor(for: peer) != nil { nearby.delegate?.didReceivePong(from: peer) } else { nearby.sendPing(to: peer) }
    }

    public func resumeSends(
        to peer: Peer, onItemCompleted: @escaping @MainActor (Result<Void, TransferSendError>) -> Void
    ) -> [Progress] { nearby.resumeSends(to: peer, onItemCompleted: onItemCompleted) }
    public func setAside(transferID: String) -> Bool { nearby.setAside(transferID: transferID) }
    public func setEncryptsFiles(_ encrypts: Bool) { nearby.setEncryptsFiles(encrypts) }
    public func setInBackground(_ isInBackground: Bool) { nearby.setInBackground(isInBackground) }
    public func connect(to peer: Peer, isReconnect: Bool) { nearby.connect(to: peer, isReconnect: isReconnect) }
    public func cancelConnection(to peer: Peer) { nearby.cancelConnection(to: peer) }
    public func sendContact(data: Data, to peer: Peer) { nearby.sendContact(data: data, to: peer) }
    public func sendPong(to peer: Peer) { nearby.sendPong(to: peer) }
    public func acceptInvitation(from peer: Peer) { nearby.acceptInvitation(from: peer) }
    public func declineInvitation(from peer: Peer) { nearby.declineInvitation(from: peer) }
    public func refreshDiscovery() { nearby.refreshDiscovery() }
}
