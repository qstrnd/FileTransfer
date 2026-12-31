import CoreNetworking
import CoreSystem
import CoreSystemInterfaces
import CoreUtilities
import Domain
import Foundation
import OSLog

/// Two ways to reach a nearby device behind one `NearbySessionService`.
///
/// The connection to the device (`NetworkNearbyService`) finds it and carries
/// requests, texts and pings. Photos and files are uploaded to the device's own
/// HTTPS server when it can be reached, because the system can continue an
/// upload while the app is in the background; otherwise the same uploads go over
/// the connection too (see `TransportPolicy`). The rest of the app can't tell the
/// difference.
@MainActor
public final class HybridNearbyService: NearbySessionService {
    nonisolated private static let log = Logger(subsystem: "com.qstrnd.FileTransfer", category: "HybridTransfer")

    public weak var delegate: (any NearbySessionServiceDelegate)?

    private let direct: any PeerConnectionService
    private let server: any FileTransferServerGate
    private let endpointResolver: any PeerEndpointResolving
    private let policy: any TransportPolicy
    private let httpSender: any HTTPTransferSending
    /// Nil when `TransferFeatureFlags.backgroundTransferAndLiveActivity` is
    /// off — no activities are requested anywhere in the stack.
    private let activityGate: (any TransferActivityGate)?
    private let uploadAuthorizer: any UploadAuthorizing
    private let certificate: () -> DeviceCertificate?

    public init(
        direct: any PeerConnectionService = NetworkNearbyService(),
        server: any FileTransferServerGate = HTTPFileTransferServer(defaults: .standard),
        endpointResolver: any PeerEndpointResolving = BonjourPeerEndpointResolver(),
        policy: any TransportPolicy = DefaultTransportPolicy(),
        httpSender: (any HTTPTransferSending)? = nil,
        unfinishedSends: (any UnfinishedSendGate)? = nil,
        activityGate: (any TransferActivityGate)? =
            TransferFeatureFlags.backgroundTransferAndLiveActivity ? TransferActivityController() : nil,
        uploadAuthorizer: any UploadAuthorizing = UploadTokenAuthorizer.shared,
        backgroundKeeper: any BackgroundTimeGate = BackgroundActivityKeeper.forTransfers(),
        certificate: @autoclosure @escaping () -> DeviceCertificate? = .device
    ) {
        self.certificate = certificate
        self.backgroundKeeper = backgroundKeeper
        self.uploadAuthorizer = uploadAuthorizer
        self.direct = direct
        self.server = server
        self.endpointResolver = endpointResolver
        self.policy = policy
        self.activityGate = activityGate
        // Mini composition root for the transfer stack: the coordinator needs
        // the same connection (for transferID-preserving fallback), the
        // same resolver (for endpoint refresh between retries), and the same
        // activity gate (so send + receive activities share one controller).
        // The upload client is the shared background-session instance so cold
        // background launches can reattach it before any facade exists.
        self.httpSender = httpSender ?? HTTPTransferSendCoordinator(
            uploadGate: BackgroundURLSessionUploadClient.shared,
            endpointResolver: endpointResolver,
            link: direct,
            activityGate: activityGate,
            store: unfinishedSends
        )
        direct.delegate = self
        direct.onUpload = { [server] in server.receive($0) }
        server.delegate = self
        server.onPlainPort = { [direct] in direct.plainUploadPort = $0 }
        self.httpSender.onIdle = { [weak self] in
            self?.transferStackActivityChanged()
        }
        self.httpSender.onWake = { [weak self] in self?.backgroundKeeper.renew() }
        backgroundKeeper.onSystemDisplay = { activityGate?.setHidden($0) }
        backgroundKeeper.progress = { [weak self] in self?.bytesOnTheWay ?? (0, 0) }
        backgroundKeeper.isDone = { [weak self] in
            guard let self else { return true }
            // A tally stays until its transfer is complete or given up.
            return receiveTallies.isEmpty && !self.httpSender.hasPausedSends
        }
    }

    // MARK: - Progress of everything

    /// Items arriving right now, by key.
    private var arriving: [String: (bytes: Int64, size: Int64)] = [:]

    private var bytesOnTheWay: (done: Int64, total: Int64) {
        let sending = httpSender.bytesOnTheWay
        return arriving.values.reduce((sending.sent, sending.total)) { ($0.0 + $1.bytes, $0.1 + $1.size) }
    }

    // MARK: - Receive-side Live Activity accounting

    /// Distinct received member-keys per transferID; a transfer's activity
    /// ends in success when the count reaches the expected total. Keyed
    /// member format: media "<index>" (logical items; LP videos excluded),
    /// files "<index>". Mixed-transport batches merge naturally because the
    /// fallback preserves the transferID.
    private var receiveTallies: [String: (received: Set<Int>, total: Int)] = [:]

    private func trackReceiveStart(transferID: String, totalCount: Int, peer: Peer) {
        guard receiveTallies[transferID] == nil else { return }
        receiveTallies[transferID] = ([], totalCount)
        activityGate?.startActivity(
            key: transferID, peerName: peer.displayName,
            direction: .receive, totalItems: totalCount
        )
    }

    /// Progress in between items, which matters when there's only one, and large.
    private func trackReceiveBytes(_ bytes: Int64, of size: Int64, item: IncomingTransferItemInfo) {
        guard let tally = receiveTallies[item.transferID], size > 0 else { return }
        let part = item.kind == .livePhotoVideo ? 0 : Double(bytes) / Double(size)
        activityGate?.updateActivity(
            key: item.transferID,
            progress: min(1, (Double(tally.received.count) + part) / Double(max(1, tally.total))),
            completedItems: tally.received.count)
    }

    private func trackReceiveItem(transferID: String, index: Int, totalCount: Int, peer: Peer) {
        // A start can be missed (out-of-order arrival); create the tally lazily.
        trackReceiveStart(transferID: transferID, totalCount: totalCount, peer: peer)
        guard var tally = receiveTallies[transferID] else { return }
        tally.received.insert(index)
        receiveTallies[transferID] = tally
        if tally.received.count >= tally.total {
            receiveTallies[transferID] = nil
            activityGate?.updateActivity(key: transferID, progress: 1, completedItems: tally.total)
            activityGate?.endActivity(key: transferID, outcome: .success)
        } else {
            activityGate?.updateActivity(
                key: transferID,
                progress: Double(tally.received.count) / Double(max(1, tally.total)),
                completedItems: tally.received.count
            )
        }
    }

    // MARK: - NearbySessionService (over the connection)

    /// The device's key can't be read before the first unlock after a restart.
    /// Nothing starts until then: with another key, this would be a stranger to
    /// everyone who knows the device.
    private var waitForKey: Task<Void, Never>?

    public func start(displayName: String) {
        waitForKey?.cancel()
        guard let deviceID = certificate()?.deviceID else {
            Self.log.warning("no key yet — trying again")
            waitForKey = Task { [weak self] in
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                self?.start(displayName: displayName)
            }
            return
        }
        stopDeferred = false
        direct.start(displayName: displayName)
        server.start()
        if TransferFeatureFlags.httpDataPlane { endpointResolver.start() }
        httpSender.setLocalIdentity(deviceID: deviceID)
        // Started again while running, for a new name: transfers go on.
        guard !isStarted else { return }
        isStarted = true
        // Receives that never completed (suspension killed the listener while
        // the sender's retries also ran out) end honestly on the next launch.
        for transferID in receiveTallies.keys {
            activityGate?.endActivity(key: transferID, outcome: .failure)
        }
        receiveTallies.removeAll()
    }

    /// Stops the session — but not out from under an in-flight transfer.
    ///
    /// The view model calls stop() on every backgrounding. With background
    /// continuation enabled and a transfer running (outgoing batches or
    /// inbound receptions), tearing the connection down here is what made the peer see
    /// us as "disconnected" the instant we backgrounded, mid-transfer. So
    /// instead the whole teardown is deferred: the connection and the endpoint resolver
    /// stay up (pongs keep flowing and upload retries can re-resolve while
    /// the process lives), the server keeps listening for the rest of the batch, and a background task keeps the
    /// process alive as long as iOS allows. The deferred stop completes when
    /// the transfer stack goes idle — or is cancelled by the next start().
    /// Uploads themselves are never cancelled; they continue in nsurlsessiond
    /// even after the process suspends.
    public func refreshDiscovery() { direct.refreshDiscovery() }

    public var isReceiving: Bool { server.activeReceptionCount > 0 || unpacking > 0 }
    /// Folders that arrived and are being unpacked.
    private var unpacking = 0 { didSet { transferStackActivityChanged() } }

    public func stop() {
        waitForKey?.cancel()
        isStarted = false
        let transfersActive = TransferFeatureFlags.backgroundTransferAndLiveActivity
            && (!httpSender.isIdle || server.isBusy || unpacking > 0)
        guard transfersActive else {
            stopDeferred = false
            direct.stop()
            endpointResolver.stop()
            server.stop()
            backgroundKeeper.hasActiveWork = false
            return
        }
        Self.log.info("stop deferred — transfers in flight (sendsIdle=\(self.httpSender.isIdle) receptions=\(self.server.activeReceptionCount))")
        stopDeferred = true
        backgroundKeeper.hasActiveWork = true
    }

    public func setEncryptsFiles(_ encrypts: Bool) {
        httpSender.encryptsFiles = encrypts
        server.takesPlainUploads = !encrypts
    }

    public func setInBackground(_ isInBackground: Bool) { httpSender.setInBackground(isInBackground) }

    private let backgroundKeeper: any BackgroundTimeGate
    /// A stop() arrived while transfers were in flight; complete it when the
    /// transfer stack goes idle (see `transferStackActivityChanged`).
    private var stopDeferred = false
    private var isStarted = false

    /// Called whenever sends go idle or the reception count changes; keeps
    /// the background task alive exactly as long as there is transfer work,
    /// and finishes a deferred stop once nothing is in flight.
    private func transferStackActivityChanged() {
        guard TransferFeatureFlags.backgroundTransferAndLiveActivity else { return }
        let busy = !httpSender.isIdle || server.isBusy || unpacking > 0
        ScreenAwakeKeeper.shared.keepAwake(busy, for: .transfer)
        backgroundKeeper.hasActiveWork = busy
        if stopDeferred && !busy {
            Self.log.info("deferred stop completing — transfer stack idle")
            stopDeferred = false
            direct.stop()
            endpointResolver.stop()
            server.stop()
        }
    }

    public func connect(to peer: Peer, isReconnect: Bool) { direct.connect(to: peer, isReconnect: isReconnect) }
    public func cancelConnection(to peer: Peer)           { direct.cancelConnection(to: peer) }
    public func disconnect(from peer: Peer) {
        keepApart(from: peer)
        direct.disconnect(from: peer)
    }

    public func forget(_ peer: Peer) {
        keepApart(from: peer)
        if let id = peer.deviceID { uploadAuthorizer.revoke(peerDeviceID: id) }
    }

    /// One of the two disconnected on purpose, so nothing goes on between them
    /// until they connect again.
    private func keepApart(from peer: Peer) {
        httpSender.hold(peer)
        if let id = peer.deviceID { server.requireNewToken(from: id) }
    }
    public func send(text: String, to peer: Peer)         { direct.send(text: text, to: peer) }
    public func sendContact(data: Data, to peer: Peer)    { direct.sendContact(data: data, to: peer) }
    public func sendPing(to peer: Peer)                   { direct.sendPing(to: peer) }
    public func compareKeys(with peer: Peer)              { direct.compareKeys(with: peer) }
    public func answerComparison(_ matches: Bool, to peer: Peer) { direct.answerComparison(matches, to: peer) }
    public func sendPong(to peer: Peer)                   { direct.sendPong(to: peer) }
    public func acceptInvitation(from peer: Peer)         { direct.acceptInvitation(from: peer) }
    public func declineInvitation(from peer: Peer)        { direct.declineInvitation(from: peer) }

    // MARK: - Data plane (media/files — HTTPS, or the connection)

    @discardableResult
    public func sendMedia(_ files: [MediaFileToSend], to peer: Peer, onItemCompleted: @escaping @MainActor (Result<Void, TransferSendError>) -> Void) -> [Progress] {
        defer { transferStackActivityChanged() }
        return httpSender.sendMedia(
            files, to: peer, endpoint: endpoint(for: .media, to: peer, files: files.map(\.url)), onItemCompleted: onItemCompleted)
    }

    @discardableResult
    public func sendFiles(_ files: [FileToSend], to peer: Peer, onItemCompleted: @escaping @MainActor (Result<Void, TransferSendError>) -> Void) -> [Progress] {
        defer { transferStackActivityChanged() }
        return httpSender.sendFiles(
            files, to: peer, endpoint: endpoint(for: .file, to: peer, files: files.map(\.url)), onItemCompleted: onItemCompleted)
    }

    public func resumeSends(
        to peer: Peer, onItemCompleted: @escaping @MainActor (Result<Void, TransferSendError>) -> Void
    ) -> [Progress] {
        defer { transferStackActivityChanged() }
        return httpSender.unfinished(for: peer).flatMap { httpSender.resume($0, onItemCompleted: onItemCompleted) }
    }

    public func setAside(transferID: String) -> Bool {
        guard server.setAside(transferID: transferID) else { return false }
        if receiveTallies.removeValue(forKey: transferID) != nil {
            activityGate?.endActivity(key: transferID, outcome: .failure)
        }
        return true
    }

    /// The peer's server, or nil to use the connection.
    private func endpoint(for payload: TransferPayloadKind, to peer: Peer, files: [URL]) -> PeerEndpoint? {
        guard TransferFeatureFlags.httpDataPlane, let deviceID = peer.deviceID else { return nil }
        let totalBytes = files.reduce(Int64(0)) { sum, url in
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int64
            return sum + (size ?? 0)
        }
        let transport = policy.transport(
            payload: payload, totalBytes: totalBytes, endpoint: endpointResolver.cachedEndpoint(for: deviceID))
        guard case .http(let endpoint) = transport else {
            Self.log.info("\(files.count) file(s), \(totalBytes) bytes go over the connection")
            return nil
        }
        Self.log.info("\(files.count) file(s), \(totalBytes) bytes go to the server")
        return endpoint
    }
}

// MARK: - NearbySessionServiceDelegate (forwarded from the connection)

extension HybridNearbyService: NearbySessionServiceDelegate {
    public func didDiscover(peer: Peer)                  { delegate?.didDiscover(peer: peer) }
    public func didLose(peer: Peer)                      { delegate?.didLose(peer: peer) }
    public func didConnect(peer: Peer)                   { delegate?.didConnect(peer: peer) }
    public func didDisconnect(peer: Peer)                { delegate?.didDisconnect(peer: peer) }
    public func didSayGoodbye(peer: Peer) {
        keepApart(from: peer)
        delegate?.didSayGoodbye(peer: peer)
    }
    public func didFindIncompatible(peer: Peer, _ compatibility: PeerCompatibility) {
        delegate?.didFindIncompatible(peer: peer, compatibility)
    }
    public func didReceiveInvitation(from peer: Peer)    { delegate?.didReceiveInvitation(from: peer) }
    public func didReceiveReconnectInvitation(from peer: Peer) { delegate?.didReceiveReconnectInvitation(from: peer) }
    public func didCancelInvitation(from peer: Peer)     { delegate?.didCancelInvitation(from: peer) }
    public func didIdentify(_ peer: Peer, as known: Peer) { delegate?.didIdentify(peer, as: known) }
    public func didCompareKeys(with peer: Peer, code: String) { delegate?.didCompareKeys(with: peer, code: code) }
    public func didAnswerComparison(_ matches: Bool, from peer: Peer) { delegate?.didAnswerComparison(matches, from: peer) }
    public func didReceive(message: TransferMessage)     { delegate?.didReceive(message: message) }
    public func didReceiveContact(data: Data, from peer: Peer) { delegate?.didReceiveContact(data: data, from: peer) }
    public func didReceivePing(from peer: Peer)          { delegate?.didReceivePing(from: peer) }
    public func didReceivePong(from peer: Peer)          { delegate?.didReceivePong(from: peer) }

    public func didAbandonTransfer(transferID: String, from peer: Peer) {
        if receiveTallies.removeValue(forKey: transferID) != nil {
            activityGate?.endActivity(key: transferID, outcome: .failure)
        }
        if let id = peer.deviceID { server.discard(transferID: transferID, from: id) }
        delegate?.didAbandonTransfer(transferID: transferID, from: peer)
    }

    public func didReportReceived(_ bytes: Int64, ofItem itemKey: String, from peer: Peer) {
        httpSender.peerReceived(bytes, ofItem: itemKey, from: peer)
    }

    public func didBecomeReadyForUploads(peer: Peer) {
        httpSender.peerReady(peer)
        transferStackActivityChanged()
        if !httpSender.unfinished(for: peer).isEmpty { delegate?.didFindUnfinishedSends(to: peer) }
    }

    private func startedMedia(transferID: String, totalCount: Int, from peer: Peer) {
        trackReceiveStart(transferID: transferID, totalCount: totalCount, peer: peer)
        delegate?.didStartReceivingMedia(transferID: transferID, totalCount: totalCount, from: peer)
    }

    public func didReceiveMediaItem(
        transferID: String, index: Int, totalCount: Int,
        at url: URL, kind: MediaFileKind, fileName: String?,
        from peer: Peer
    ) {
        // LP companion videos share their still's logical index; only count
        // logical items against the total.
        if kind != .livePhotoVideo {
            trackReceiveItem(transferID: transferID, index: index, totalCount: totalCount, peer: peer)
        }
        delegate?.didReceiveMediaItem(
            transferID: transferID, index: index, totalCount: totalCount,
            at: url, kind: kind, fileName: fileName, from: peer
        )
    }

    private func startedFiles(transferID: String, totalCount: Int, from peer: Peer) {
        trackReceiveStart(transferID: transferID, totalCount: totalCount, peer: peer)
        delegate?.didStartReceivingFile(transferID: transferID, totalCount: totalCount, from: peer)
    }

    public func didReceiveFile(
        transferID: String, index: Int, totalCount: Int,
        at url: URL, name: String,
        from peer: Peer
    ) {
        trackReceiveItem(transferID: transferID, index: index, totalCount: totalCount, peer: peer)
        delegate?.didReceiveFile(
            transferID: transferID, index: index, totalCount: totalCount,
            at: url, name: name, from: peer
        )
    }
}

// MARK: - FileTransferServerDelegate (HTTP receptions → same delegate callbacks)

extension HybridNearbyService: FileTransferServerDelegate {
    // HTTP receptions funnel through the same forwarding methods the
    // delegate path uses, so delegate fan-out and Live Activity accounting
    // live in exactly one place per event.

    public func serverDidStartReceiving(item: IncomingTransferItemInfo, from peer: Peer) {
        switch item.payload {
        case .media:
            // Like the direct path: LP companion videos never announce
            // a transfer start.
            guard item.kind != .livePhotoVideo else { return }
            startedMedia(transferID: item.transferID, totalCount: item.total, from: peer)
        case .file:
            startedFiles(transferID: item.transferID, totalCount: item.total, from: peer)
        }
    }

    public func serverDidReceive(item: IncomingTransferItemInfo, at url: URL, from peer: Peer) {
        arriving[item.itemKey] = nil
        switch item.payload {
        case .media:
            didReceiveMediaItem(
                transferID: item.transferID, index: item.index, totalCount: item.total,
                at: url, kind: item.kind, fileName: item.fileName, from: peer
            )
        case .file:
            guard item.isFolder == true else { return handOver(item, at: url, named: item.fileName ?? "file", from: peer) }
            unpacking += 1
            Task {
                // Once it's handed over, since the wait for it goes on until then.
                defer { unpacking -= 1 }
                let name = Self.folderName(of: item)
                if let folder = await FolderUnpacker.unpack(url, named: name) {
                    handOver(item, at: folder, named: name, from: peer)
                } else {
                    handOver(item, at: url, named: item.fileName ?? "file", from: peer)
                }
            }
        }
    }

    private func handOver(_ item: IncomingTransferItemInfo, at url: URL, named name: String, from peer: Peer) {
        didReceiveFile(transferID: item.transferID, index: item.index, totalCount: item.total, at: url, name: name, from: peer)
    }

    /// Without the ending it has as an archive.
    private static func folderName(of item: IncomingTransferItemInfo) -> String {
        let name = item.fileName ?? ""
        let own = name.lowercased().hasSuffix(".zip") ? String(name.dropLast(4)) : name
        return SafeFileName.sanitize(own) ?? "Folder"
    }

    public func serverIsReceiving(item: IncomingTransferItemInfo, bytes: Int64, of size: Int64, from peer: Peer) {
        arriving[item.itemKey] = (bytes, size)
        direct.reportReceived(bytes, ofItem: item.itemKey, to: peer)
        trackReceiveBytes(bytes, of: size, item: item)
        delegate?.didReceiveBytes(bytes, of: size, ofItem: item.itemKey, from: peer)
    }

    public func serverReceptionActivityChanged() {
        if !server.isBusy { arriving = [:] }
        transferStackActivityChanged()
    }
}
