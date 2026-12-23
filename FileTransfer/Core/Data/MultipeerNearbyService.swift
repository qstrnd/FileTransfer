import Foundation
import MultipeerConnectivity
import OSLog

/// Invitation timeout in seconds — shared between the MPC call and the VM failsafe.
let mcInvitationTimeout: TimeInterval = 30

@MainActor
final class MultipeerNearbyService: NSObject, NearbySessionService {
    nonisolated private static let log = Logger(subsystem: "com.qstrnd.FileTransfer", category: "MPC")
    private static let serviceType = "ft-demo"
    nonisolated private static let discoveryKey: String = "deviceID"
    /// Announces that this version understands `cancelContext`. Older versions
    /// would take a cancellation for a second connection request, so they are
    /// never sent one; their prompt times out as before.
    nonisolated private static let cancelKey: String = "cancel"

    weak var delegate: (any NearbySessionServiceDelegate)?

    private var myPeerID: MCPeerID?
    /// One `MCSession` per remote peer, keyed by `Peer.id` (display name).
    ///
    /// A single shared session is a mesh: every member must link to every
    /// other member, so a third peer joining slows the whole group down, and
    /// `MCSession.disconnect()` — the only way to leave — drops *everyone*.
    /// Per-peer sessions make each link independent: adding or removing one
    /// peer never touches the others.
    private var sessions: [String: MCSession] = [:]
    /// Carriers of the last cancellation sent to each peer; see `cancelConnection`.
    private var cancelSessions: [String: MCSession] = [:]
    private var advertiser: MCNearbyServiceAdvertiser?
    private var browser: MCNearbyServiceBrowser?

    /// Pending invitation handlers keyed by inviter display name, so two
    /// overlapping invitations can't clobber each other's handler.
    private var invitationHandlers: [String: InvitationHandler] = [:]
    /// `MCPeerID`s of pending inviters — the advertiser can hear an invite
    /// before the browser has reported the inviter, so the registry may not
    /// know them yet.
    private var pendingInviterIDs: [String: MCPeerID] = [:]
    // PeerRegistry owns the discovery map. Session events must NOT mutate it —
    // only browser events (foundPeer/lostPeer) and stop() do. See PeerRegistry.swift.
    nonisolated(unsafe) private var registry = PeerRegistry()
    /// Issues/stores the per-session HTTP upload tokens (see `UploadAuthorizing`).
    nonisolated let uploadAuthorizer: any UploadAuthorizing = UploadTokenAuthorizer.shared

    /// MC hands the handler over on its own queue; it is only ever called on
    /// the main actor, once.
    nonisolated private struct InvitationHandler: @unchecked Sendable {
        let respond: (Bool, MCSession?) -> Void
    }

    // MARK: - NearbySessionService

    func start(displayName: String, deviceID: UUID) {
        MultipeerNearbyService.log.info("start displayName=\(displayName, privacy: .public) deviceID=\(deviceID, privacy: .public)")
        let peerID = MCPeerID(displayName: displayName)
        myPeerID = peerID

        let info = [Self.discoveryKey: deviceID.uuidString, Self.cancelKey: "1"]
        let newAdvertiser = MCNearbyServiceAdvertiser(peer: peerID, discoveryInfo: info, serviceType: Self.serviceType)
        newAdvertiser.delegate = self
        newAdvertiser.startAdvertisingPeer()
        advertiser = newAdvertiser

        let newBrowser = MCNearbyServiceBrowser(peer: peerID, serviceType: Self.serviceType)
        newBrowser.delegate = self
        newBrowser.startBrowsingForPeers()
        browser = newBrowser
        MultipeerNearbyService.log.debug("advertiser + browser started")
    }

    func stop() {
        MultipeerNearbyService.log.info("stop")
        advertiser?.stopAdvertisingPeer()
        browser?.stopBrowsingForPeers()
        sessions.values.forEach { $0.disconnect() }
        sessions = [:]
        cancelSessions = [:]
        advertiser = nil; browser = nil; retiredBrowser = nil; myPeerID = nil
        invitationHandlers.values.forEach { $0.respond(false, nil) }
        invitationHandlers = [:]
        pendingInviterIDs = [:]
        registry.reset()
        uploadAuthorizer.revokeAll()
    }

    /// Restarts browsing: MPC then reports `foundPeer` again for every peer
    /// still advertising. Sessions belong to the session objects, not the
    /// browser, so connected peers stay connected.
    ///
    /// A fresh browser replaces the old one rather than restarting it.
    /// Calling `stopBrowsingForPeers()` then `startBrowsingForPeers()` on the
    /// same browser crashed the app every few minutes with another device
    /// nearby (EXC_BREAKPOINT in CFNetwork's `_BrowserCancel`, a fraction of a
    /// second after the restart), with or without a pause between the two.
    /// The stopped browser is kept alive until the next rescan so its
    /// asynchronous shutdown never runs against a freed object.
    func refreshDiscovery() {
        guard let old = browser, let myPeerID else { return }
        MultipeerNearbyService.log.debug("refreshDiscovery — replacing browser")
        old.delegate = nil
        old.stopBrowsingForPeers()
        retiredBrowser = old

        let fresh = MCNearbyServiceBrowser(peer: myPeerID, serviceType: Self.serviceType)
        fresh.delegate = self
        fresh.startBrowsingForPeers()
        browser = fresh
    }

    /// The browser the last rescan replaced; see `refreshDiscovery`.
    private var retiredBrowser: MCNearbyServiceBrowser?

    /// Replaces any existing session for `peerID` with a fresh one. A stale
    /// session's late `.notConnected` is filtered out by identity in the
    /// state callback, so the replacement can't be torn down by it.
    private func makeSession(for peerID: MCPeerID) -> MCSession? {
        guard let myPeerID else { return nil }
        sessions[peerID.displayName]?.disconnect()
        let session = MCSession(peer: myPeerID, securityIdentity: nil, encryptionPreference: .required)
        session.delegate = self
        sessions[peerID.displayName] = session
        return session
    }

    /// The live session for `peer` plus the `MCPeerID` it is linked to, or nil
    /// if there is no session. The session's own connected peer wins over the
    /// registry: after a same-name relaunch the registry may already hold the
    /// new `MCPeerID` while this session still talks to the old one.
    private func link(to peer: Peer) -> (session: MCSession, peerID: MCPeerID)? {
        guard let session = sessions[peer.id],
              let peerID = session.connectedPeers.first(where: { $0.displayName == peer.id })
                ?? registry.mcPeerID(for: peer.id) else { return nil }
        return (session, peerID)
    }

    func connect(to peer: Peer, isReconnect: Bool) {
        guard let browser, let peerID = registry.mcPeerID(for: peer.id), let session = makeSession(for: peerID) else {
            MultipeerNearbyService.log.warning("connect — peerID not found for \(peer.displayName, privacy: .public)")
            return
        }
        let context = isReconnect ? Self.reconnectContext : nil
        MultipeerNearbyService.log.info("connect — inviting \(peer.displayName, privacy: .public) isReconnect=\(isReconnect) timeout=\(mcInvitationTimeout)s")
        browser.invitePeer(peerID, to: session, withContext: context, timeout: mcInvitationTimeout)
    }

    /// There is no link to a peer that hasn't answered, and MPC can't recall an
    /// invitation. An invitation is the only thing that reaches it, so the
    /// cancellation travels as one, marked by its context.
    func cancelConnection(to peer: Peer) {
        MultipeerNearbyService.log.info("cancelConnection — \(peer.displayName, privacy: .public)")
        // Forgotten first, so its late `.notConnected` isn't taken for an answer.
        // If the peer accepted a moment ago, this also breaks that link.
        sessions.removeValue(forKey: peer.id)?.disconnect()
        guard let browser, let myPeerID, registry.understandsCancel(peer.id),
              let peerID = registry.mcPeerID(for: peer.id) else { return }
        // Never connects: the peer always refuses it. MPC needs it alive until then.
        let session = MCSession(peer: myPeerID, securityIdentity: nil, encryptionPreference: .required)
        cancelSessions[peer.id] = session
        browser.invitePeer(peerID, to: session, withContext: Self.cancelContext, timeout: mcInvitationTimeout)
    }

    /// The inviting peer withdrew: refuses its pending invitation and reports
    /// it, unless it was already answered.
    private func invitationCancelled(by peer: Peer) {
        pendingInviterIDs.removeValue(forKey: peer.id)
        guard let pending = invitationHandlers.removeValue(forKey: peer.id) else { return }
        pending.respond(false, nil)
        delegate?.didCancelInvitation(from: peer)
    }

    func sendPing(to peer: Peer) { sendControlBytes(Self.pingMagic, to: peer) }

    /// Gives the newly connected peer a fresh secret for uploading to this
    /// device's HTTP server. Sent over the encrypted MPC session only.
    private func sendUploadToken(to peer: Peer) {
        guard let deviceID = peer.deviceID else { return }
        let token = uploadAuthorizer.issueToken(for: deviceID)
        sendControlBytes(Self.tokenMagic + Array(token.utf8), to: peer)
    }
    func sendPong(to peer: Peer) { sendControlBytes(Self.pongMagic, to: peer) }

    private func sendControlBytes(_ bytes: [UInt8], to peer: Peer) {
        guard let link = link(to: peer) else { return }
        try? link.session.send(Data(bytes), toPeers: [link.peerID], with: .reliable)
    }

    func disconnect(from peer: Peer) {
        MultipeerNearbyService.log.info("disconnect — severing session for \(peer.displayName, privacy: .public)")
        // Only this peer's session is torn down; other peers keep theirs.
        // The registry is NOT modified — the peer remains available for
        // re-invitation without needing rediscovery. The session stays in
        // `sessions` until its own `.notConnected` arrives, so the delegate
        // still hears about the disconnect.
        sessions[peer.id]?.disconnect()
    }

    func send(text: String, to peer: Peer) {
        guard case let (session, peerID)? = link(to: peer), let data = text.data(using: .utf8) else {
            MultipeerNearbyService.log.warning("send — prerequisites missing for \(peer.displayName, privacy: .public)")
            return
        }
        MultipeerNearbyService.log.debug("send \(data.count)B to \(peer.displayName, privacy: .public)")
        try? session.send(data, toPeers: [peerID], with: .reliable)
    }

    func sendContact(data vCardData: Data, to peer: Peer) {
        guard case let (session, peerID)? = link(to: peer) else {
            MultipeerNearbyService.log.warning("sendContact — prerequisites missing for \(peer.displayName, privacy: .public)")
            return
        }
        var payload = Data(Self.contactMagic)
        payload.append(vCardData)
        MultipeerNearbyService.log.debug("sendContact \(payload.count)B to \(peer.displayName, privacy: .public)")
        try? session.send(payload, toPeers: [peerID], with: .reliable)
    }

    // 0xFF cannot be the first byte of a valid UTF-8 string, making all control payloads unambiguous.
    nonisolated private static let contactMagic: [UInt8] = [0xFF, 0x63, 0x74]  // 'c','t'
    nonisolated private static let pingMagic:    [UInt8] = [0xFF, 0x70, 0x69]  // 'p','i'
    nonisolated private static let pongMagic:    [UInt8] = [0xFF, 0x70, 0x6F]  // 'p','o'
    /// Resources being received right now, across all sessions.
    private var resourcesInFlight = 0
    var isReceiving: Bool { resourcesInFlight > 0 }

    nonisolated private static let tokenMagic:   [UInt8] = [0xFF, 0x74, 0x6B]  // 't','k'
    /// Followed by a transferID: the sender gave up on that batch. Older
    /// versions ignore it (0xFF makes it invalid UTF-8, so not a text message).
    nonisolated private static let abandonMagic: [UInt8] = [0xFF, 0x61, 0x62]  // 'a','b'
    // Context byte sent with reconnect invitations so the receiver can auto-accept.
    nonisolated private static let reconnectContext = Data([0xFE, 0x52])        // 0xFE + 'R'
    /// Context bytes of an invitation that withdraws the previous one.
    nonisolated private static let cancelContext = Data([0xFE, 0x43])           // 0xFE + 'C'

    func sendMedia(_ files: [MediaFileToSend], to peer: Peer, onItemCompleted: @escaping @MainActor (Result<Void, TransferSendError>) -> Void) -> [Progress] {
        // One transferID per batch — hyphens stripped so "_" stays an unambiguous delimiter.
        sendMedia(files, to: peer,
                  transferID: UUID().uuidString.replacingOccurrences(of: "-", with: ""),
                  onItemCompleted: onItemCompleted)
    }

    /// Internal overload with an explicit transferID so the hybrid facade can
    /// fall back to MPC mid-batch while the receiver keeps accumulating items
    /// under the transferID the HTTP-delivered items already used.
    func sendMedia(_ files: [MediaFileToSend], to peer: Peer, transferID: String, onItemCompleted: @escaping @MainActor (Result<Void, TransferSendError>) -> Void) -> [Progress] {
        guard case let (session, peerID)? = link(to: peer) else { return [] }
        let onItemCompleted = abandoningOnFailure(transferID, to: peer, itemCount: files.count, onItemCompleted)
        var progresses: [Progress] = []
        for file in files {
            let resource = MediaTransferResource(transferID: transferID, from: file)
            let completion: @Sendable (Error?) -> Void = { error in
                if let error {
                    MultipeerNearbyService.log.error(
                        "sendMedia error idx=\(file.logicalIndex) kind=\(file.kind.rawValue, privacy: .public): \(error.localizedDescription, privacy: .public)"
                    )
                }
                let result: Result<Void, TransferSendError> =
                    error.map { .failure(.multipeerFailed($0.localizedDescription)) } ?? .success(())
                Task { @MainActor in onItemCompleted(result) }
            }
            if let progress = session.sendResource(at: file.url, withName: resource.name, toPeer: peerID, withCompletionHandler: completion) {
                progresses.append(progress)
            }
        }
        return progresses
    }

    func sendFiles(_ files: [FileToSend], to peer: Peer, onItemCompleted: @escaping @MainActor (Result<Void, TransferSendError>) -> Void) -> [Progress] {
        sendFiles(files, to: peer,
                  transferID: UUID().uuidString.replacingOccurrences(of: "-", with: ""),
                  onItemCompleted: onItemCompleted)
    }

    /// Internal overload with an explicit transferID — see `sendMedia(_:to:transferID:onItemCompleted:)`.
    func sendFiles(_ files: [FileToSend], to peer: Peer, transferID: String, onItemCompleted: @escaping @MainActor (Result<Void, TransferSendError>) -> Void) -> [Progress] {
        guard case let (session, peerID)? = link(to: peer) else { return [] }
        let onItemCompleted = abandoningOnFailure(transferID, to: peer, itemCount: files.count, onItemCompleted)
        var progresses: [Progress] = []
        for file in files {
            let resource = FileTransferResource(
                transferID: transferID, index: file.index, total: file.total, fileName: file.name
            )
            let completion: @Sendable (Error?) -> Void = { error in
                if let error {
                    MultipeerNearbyService.log.error(
                        "sendFiles error idx=\(file.index): \(error.localizedDescription, privacy: .public)"
                    )
                }
                let result: Result<Void, TransferSendError> =
                    error.map { .failure(.multipeerFailed($0.localizedDescription)) } ?? .success(())
                Task { @MainActor in onItemCompleted(result) }
            }
            if let progress = session.sendResource(at: file.url, withName: resource.name, toPeer: peerID, withCompletionHandler: completion) {
                progresses.append(progress)
            }
        }
        return progresses
    }

    func abandonTransfer(_ transferID: String, to peer: Peer) {
        MultipeerNearbyService.log.info("abandonTransfer \(transferID, privacy: .public) → \(peer.displayName, privacy: .public)")
        sendControlBytes(Self.abandonMagic + Array(transferID.utf8), to: peer)
    }

    /// Wraps a batch's per-item callback so that once every item has an
    /// outcome and any of them failed (cancelled included), the receiver is
    /// told to drop the batch rather than wait for items that won't come.
    private func abandoningOnFailure(
        _ transferID: String, to peer: Peer, itemCount: Int,
        _ onItemCompleted: @escaping @MainActor (Result<Void, TransferSendError>) -> Void
    ) -> @MainActor (Result<Void, TransferSendError>) -> Void {
        var settled = 0
        var failed = false
        return { [weak self] result in
            settled += 1
            if case .failure = result { failed = true }
            if settled == itemCount, failed { self?.abandonTransfer(transferID, to: peer) }
            onItemCompleted(result)
        }
    }

    func acceptInvitation(from peer: Peer) {
        MultipeerNearbyService.log.info("acceptInvitation from \(peer.displayName, privacy: .public)")
        guard let handler = invitationHandlers.removeValue(forKey: peer.id) else { return }
        // The MCPeerID that sent the invitation is the one to link to; the
        // registry is only a fallback.
        guard let peerID = pendingInviterIDs.removeValue(forKey: peer.id) ?? registry.mcPeerID(for: peer.id),
              let session = makeSession(for: peerID) else {
            handler.respond(false, nil)
            return
        }
        handler.respond(true, session)
    }

    func declineInvitation(from peer: Peer) {
        MultipeerNearbyService.log.info("declineInvitation from \(peer.displayName, privacy: .public)")
        pendingInviterIDs.removeValue(forKey: peer.id)
        invitationHandlers.removeValue(forKey: peer.id)?.respond(false, nil)
    }
}

// MARK: - MPCBatchFallback

// The transferID-preserving overloads above are exactly the fallback surface
// HTTPTransferSendCoordinator needs; the conformance is declarative.
extension MultipeerNearbyService: MPCBatchFallback {}

// MARK: - MCSessionDelegate

extension MultipeerNearbyService: MCSessionDelegate {
    nonisolated func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        let peer = registry.peer(for: peerID)
        let label: String = switch state {
            case .connected:    "connected"
            case .connecting:   "connecting"
            case .notConnected: "notConnected"
            @unknown default:   "unknown"
        }
        MultipeerNearbyService.log.info("session didChange peer=\(peerID.displayName, privacy: .public) → \(label, privacy: .public)")
        // Registry is NOT modified here. See PeerRegistry for the ownership rule.
        let sessionID = ObjectIdentifier(session)
        Task { @MainActor [weak self] in
            guard let self else { return }
            // Ignore events from a session that was already replaced (e.g. a
            // late .notConnected from the previous link after a reconnect).
            guard let current = sessions[peer.id], ObjectIdentifier(current) == sessionID else {
                MultipeerNearbyService.log.info("session didChange — stale session ignored for \(peer.displayName, privacy: .public)")
                return
            }
            switch state {
            case .connected:
                sendUploadToken(to: peer)
                delegate?.didConnect(peer: peer)
            case .notConnected:
                sessions.removeValue(forKey: peer.id)
                if let deviceID = peer.deviceID { uploadAuthorizer.revoke(peerDeviceID: deviceID) }
                delegate?.didDisconnect(peer: peer)
            default:
                break
            }
        }
    }

    /// Accept the peer's certificate explicitly. Leaving this unimplemented
    /// is a long-standing cause of slow and dropped MPC handshakes —
    /// especially between macOS and iOS.
    nonisolated func session(_ session: MCSession, didReceiveCertificate certificate: [Any]?, fromPeer peerID: MCPeerID, certificateHandler: @escaping (Bool) -> Void) {
        certificateHandler(true)
    }

    nonisolated func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        MultipeerNearbyService.log.debug("didReceive \(data.count)B from \(peerID.displayName, privacy: .public)")
        let peer = registry.peer(for: peerID)
        if data.count > Self.contactMagic.count && data.prefix(Self.contactMagic.count).elementsEqual(Self.contactMagic) {
            let vCardData = data.dropFirst(Self.contactMagic.count)
            Task { @MainActor [weak self] in self?.delegate?.didReceiveContact(data: Data(vCardData), from: peer) }
        } else if data.count > Self.tokenMagic.count && data.prefix(Self.tokenMagic.count).elementsEqual(Self.tokenMagic) {
            // The token this peer requires on our HTTP uploads to it.
            if let deviceID = peer.deviceID,
               let token = String(data: data.dropFirst(Self.tokenMagic.count), encoding: .utf8) {
                uploadAuthorizer.storeOutboundToken(token, for: deviceID)
            }
        } else if data.count > Self.abandonMagic.count && data.prefix(Self.abandonMagic.count).elementsEqual(Self.abandonMagic) {
            if let transferID = String(data: data.dropFirst(Self.abandonMagic.count), encoding: .utf8) {
                Task { @MainActor [weak self] in self?.delegate?.didAbandonTransfer(transferID: transferID, from: peer) }
            }
        } else if data.elementsEqual(Self.pingMagic) {
            Task { @MainActor [weak self] in self?.delegate?.didReceivePing(from: peer) }
        } else if data.elementsEqual(Self.pongMagic) {
            Task { @MainActor [weak self] in self?.delegate?.didReceivePong(from: peer) }
        } else if let text = String(data: data, encoding: .utf8) {
            let message = TransferMessage(senderName: peerID.displayName, text: text)
            Task { @MainActor [weak self] in self?.delegate?.didReceive(message: message) }
        }
    }

    nonisolated func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}

    nonisolated func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, with progress: Progress) {
        Task { @MainActor [weak self] in self?.resourcesInFlight += 1 }
        let peer = registry.peer(for: peerID)
        if let resource = MediaTransferResource(parsing: resourceName),
           resource.index == 0, resource.kind != .livePhotoVideo {
            Task { @MainActor [weak self] in
                self?.delegate?.didStartReceivingMedia(
                    transferID: resource.transferID, totalCount: resource.total, from: peer
                )
            }
            return
        }
        if let resource = FileTransferResource(parsing: resourceName), resource.index == 0 {
            Task { @MainActor [weak self] in
                self?.delegate?.didStartReceivingFile(
                    transferID: resource.transferID, totalCount: resource.total, from: peer
                )
            }
        }
    }

    nonisolated func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            resourcesInFlight = max(0, resourcesInFlight - 1)
        }
        guard let localURL, error == nil else { return }
        let peer = registry.peer(for: peerID)

        if let resource = MediaTransferResource(parsing: resourceName) {
            // Include kind tag in the filename so IncomingMediaTransfer can distinguish
            // LP stills from their companion videos without re-parsing the resource name.
            let kindTag = resource.kind == .livePhotoVideo ? "_lpv" : ""
            let destURL = FileManager.default.temporaryDirectory
                .appendingPathComponent(
                    "mpc_recv_\(resource.transferID)_\(resource.index)\(kindTag).\(resource.fileExtension)"
                )
            try? FileManager.default.copyItem(at: localURL, to: destURL)
            let kind = resource.kind
            let fileName = resource.fileName
            Task { @MainActor [weak self] in
                self?.delegate?.didReceiveMediaItem(
                    transferID: resource.transferID, index: resource.index, totalCount: resource.total,
                    at: destURL, kind: kind, fileName: fileName, from: peer
                )
            }
            return
        }

        if let resource = FileTransferResource(parsing: resourceName) {
            let destURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("file_recv_\(UUID().uuidString)_\(resource.fileName)")
            try? FileManager.default.copyItem(at: localURL, to: destURL)
            let name = resource.fileName
            Task { @MainActor [weak self] in
                self?.delegate?.didReceiveFile(
                    transferID: resource.transferID, index: resource.index, totalCount: resource.total,
                    at: destURL, name: name, from: peer
                )
            }
        }
    }
}

// MARK: - MCNearbyServiceAdvertiserDelegate

extension MultipeerNearbyService: MCNearbyServiceAdvertiserDelegate {
    nonisolated func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peerID: MCPeerID, withContext context: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        let peer = registry.peer(for: peerID)
        let isReconnect = context == Self.reconnectContext
        let isCancel = context == Self.cancelContext
        MultipeerNearbyService.log.info("didReceiveInvitation from \(peerID.displayName, privacy: .public) isReconnect=\(isReconnect) isCancel=\(isCancel)")
        let handler = InvitationHandler(respond: invitationHandler)
        nonisolated(unsafe) let inviterID = peerID
        Task { @MainActor [weak self] in
            guard let self else { return handler.respond(false, nil) }
            if isCancel {
                handler.respond(false, nil)
                invitationCancelled(by: peer)
                return
            }
            // A newer invite from the same peer supersedes the old one.
            invitationHandlers.updateValue(handler, forKey: peer.id)?.respond(false, nil)
            pendingInviterIDs[peer.id] = inviterID
            if isReconnect {
                delegate?.didReceiveReconnectInvitation(from: peer)
            } else {
                delegate?.didReceiveInvitation(from: peer)
            }
        }
    }

    nonisolated func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: Error) {
        MultipeerNearbyService.log.error("didNotStartAdvertising: \(error.localizedDescription, privacy: .public)")
    }
}

// MARK: - MCNearbyServiceBrowserDelegate

extension MultipeerNearbyService: MCNearbyServiceBrowserDelegate {
    nonisolated func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String: String]?) {
        let deviceID = info?[MultipeerNearbyService.discoveryKey].flatMap(UUID.init(uuidString:))
        MultipeerNearbyService.log.info("foundPeer \(peerID.displayName, privacy: .public) deviceID=\(deviceID?.uuidString ?? "nil", privacy: .public)")
        registry.peerFound(peerID, deviceID: deviceID, understandsCancel: info?[MultipeerNearbyService.cancelKey] != nil)
        let peer = registry.peer(for: peerID)
        Task { @MainActor [weak self] in self?.delegate?.didDiscover(peer: peer) }
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
        MultipeerNearbyService.log.info("lostPeer \(peerID.displayName, privacy: .public)")
        // If a peer relaunched with the same display name, foundPeer for the new
        // MCPeerID already updated the registry slot. A later lostPeer for the old
        // MCPeerID must not evict the new entry — ignore it via identity check.
        guard registry.mcPeerID(for: peerID.displayName) === peerID else {
            MultipeerNearbyService.log.info("lostPeer — stale MCPeerID ignored for \(peerID.displayName, privacy: .public)")
            return
        }
        let peer = registry.peer(for: peerID)
        registry.peerLost(displayName: peerID.displayName)
        Task { @MainActor [weak self] in self?.delegate?.didLose(peer: peer) }
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: Error) {
        MultipeerNearbyService.log.error("didNotStartBrowsing: \(error.localizedDescription, privacy: .public)")
    }
}
