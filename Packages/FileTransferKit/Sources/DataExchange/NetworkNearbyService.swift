import CoreNetworking
import CoreSystem
import Domain
import Foundation
import Network
import OSLog

/// Finds nearby devices and connects to them with Apple's Network framework:
/// Bonjour for finding, one encrypted QUIC connection per device for the rest.
/// Works over a shared network and, without one, over peer-to-peer Wi-Fi.
///
/// Both sides of a connection prove a key (`DeviceCertificate`). What that
/// means for the user is decided by the view model: a request from a known
/// device with the key it had before needs no confirmation.
@MainActor
public final class NetworkNearbyService: NearbySessionService {
    nonisolated private static let log = Logger(subsystem: "com.qstrnd.FileTransfer", category: "Nearby")
    static let bonjourType = "_ft-nearby._udp"
    private static let nameKey = "name"
    /// Requests from devices nobody accepted yet, at one time.
    static let maxStrangers = 16, maxStrangersPerHost = 4
    /// Files of one batch on their way at one time.
    private static let filesAtOnce = 3

    public weak var delegate: (any NearbySessionServiceDelegate)?

    private let source: () -> DeviceCertificate?
    /// Set while running.
    private var certificate: DeviceCertificate?
    private let uploadAuthorizer: any UploadAuthorizing
    /// Off in tests, which connect over loopback (see `devicesFound`).
    private let usesBonjour: Bool
    private let requestTimeout: Duration

    /// This device's.
    private var deviceID: UUID { certificate?.deviceID ?? UUID() }
    private var displayName = ""
    private var discovery: [Task<Void, Never>] = []
    /// Puts the current name into the running announcement.
    private var advertise: (() -> Void)?
    /// Where the listener can be reached. For tests.
    public private(set) var port: NWEndpoint.Port?

    /// Links that count, one per device. A link that was replaced or closed is
    /// no longer here, and nothing it does is reported.
    private var links: [Peer.ID: PeerLink] = [:]
    private var strangers = ConnectionLimit(total: maxStrangers, perHost: maxStrangersPerHost)
    private let room: StorageRoom
    /// How often each key got a number for a code, while the app runs.
    private var comparisonsAnswered: [String: Int] = [:]
    private var filesArriving = 0 { didSet { updateScreen() } }
    private var filesLeaving = 0 { didSet { updateScreen() } }
    private let keepScreenOn: @MainActor (Bool) -> Void

    /// A device found by Bonjour. One can be listed twice for a while: its
    /// previous launch, and the current one.
    struct Found: Equatable {
        let announcement: DeviceAnnouncement
        let name: String
        let endpoint: NWEndpoint
        /// Temporary for a device not met before.
        fileprivate(set) var deviceID: UUID

        init(announcement: DeviceAnnouncement, name: String, endpoint: NWEndpoint) {
            (self.announcement, self.name, self.endpoint) = (announcement, name, endpoint)
            deviceID = announcement.temporaryID
        }
    }
    /// In the order they appeared.
    private var found: [Found] = []
    /// Devices that proved who they are since the app started. Together with
    /// the known ones, those whose announcements are recognised.
    private var met: Set<UUID> = []
    private let knownDevices: () -> [UUID]
    /// Announcements someone else answered for.
    private var impostors: Set<DeviceAnnouncement> = []

    public init(
        certificate: @autoclosure @escaping () -> DeviceCertificate? = .device,
        knownDevices: @escaping () -> [UUID] = { [] },
        uploadAuthorizer: any UploadAuthorizing = UploadTokenAuthorizer.shared,
        room: StorageRoom = .shared,
        usesBonjour: Bool = true,
        // Longer than the prompt on the other device, so that one runs out first.
        requestTimeout: Duration = .seconds(ConnectionPolicy.requestTimeout + 2),
        keepScreenOn: @escaping @MainActor (Bool) -> Void = { ScreenAwakeKeeper.shared.keepAwake($0, for: .connection) }
    ) {
        self.keepScreenOn = keepScreenOn
        source = certificate
        self.knownDevices = knownDevices
        self.uploadAuthorizer = uploadAuthorizer
        self.usesBonjour = usesBonjour
        self.room = room
        self.requestTimeout = requestTimeout
    }

    // MARK: - Lifecycle

    public func start(displayName: String) {
        guard discovery.isEmpty else {
            rename(displayName)
            // Whoever starts it again may have forgotten who is nearby.
            return refreshDiscovery()
        }
        guard let own = source() else { return Self.log.error("start — no key") }
        Self.log.info("start")
        self.displayName = displayName
        certificate = own
        // A new announcement every time: the previous launch's entry can
        // linger, and nobody is to recognise this device by it.
        discovery = [keepRunning("listener") { [weak self] in try await self?.listen(as: DeviceAnnouncement(of: own.deviceID), with: own) }]
        if usesBonjour {
            discovery.append(keepRunning("browser") { [weak self] in try await self?.browse() })
        }
    }

    /// A new name while running: connections stay, and everyone hears of it.
    private func rename(_ name: String) {
        guard name != displayName else { return }
        displayName = name
        advertise?()
        for link in links.values where link.phase == .connected {
            link.post(.renamed(name))
        }
    }

    public func stop() {
        Self.log.info("stop")
        advertise = nil
        discovery.forEach { $0.cancel() }
        discovery = []
        port = nil
        found = []
        let open = links.values
        links = [:]
        for link in open { hangUp(link) }
        uploadAuthorizer.revokeAll()
    }

    /// The system stops both when the network changes under them.
    private func keepRunning(_ label: String, _ work: @escaping @MainActor () async throws -> Void) -> Task<Void, Never> {
        Task {
            while !Task.isCancelled {
                do { try await work() } catch {
                    if !Task.isCancelled { Self.log.error("\(label, privacy: .public) ended: \(error.localizedDescription, privacy: .public)") }
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    // MARK: - Discovery

    private func listen(as announcement: DeviceAnnouncement, with certificate: DeviceCertificate) async throws {
        let instance = announcement.instance
        let service: BonjourListenerProvider? = usesBonjour
            ? .bonjour(name: instance, type: Self.bonjourType, txtRecord: txtRecord)
            : nil
        let listener = try NetworkListener(for: service, using: PeerChannel.parameters(certificate))
            .onStateUpdate { [weak self] listener, state in
                Self.log.info("listener \(String(describing: state), privacy: .public)")
                if case .ready = state { self?.port = listener.port }
            }
        if usesBonjour {
            advertise = { [weak self] in
                guard let self else { return }
                listener.service = .init(name: instance, type: Self.bonjourType, txtRecord: txtRecord)
            }
        }
        try await listener.run { [weak self] connection in
            await self?.serve(connection)
        }
    }

    private var txtRecord: NWTXTRecord {
        NWTXTRecord([Self.nameKey: PeerMessage.cleanName(displayName)])
    }

    private func browse() async throws {
        let browser = NetworkBrowser(
            for: .bonjour(Self.bonjourType, includeTxtRecord: true),
            using: NWParameters().peerToPeerIncluded(true).prohibitedInterfaceTypes([.cellular])
        )
        try await browser.run { [weak self] endpoints in
            self?.devicesFound(endpoints.compactMap { endpoint in
                guard let announcement = DeviceAnnouncement(instance: endpoint.name),
                      let name = endpoint.txtRecord[Self.nameKey].map(PeerMessage.cleanName), !name.isEmpty
                else { return nil }
                return Found(announcement: announcement, name: name, endpoint: endpoint.nwEndpoint)
            })
        }
    }

    /// Compares what's nearby now with before, and reports the difference.
    func devicesFound(_ now: [Found]) {
        let known = met.union(knownDevices())
        let now = now.filter { !$0.announcement.isFrom(deviceID) && !impostors.contains($0.announcement) }.map { entry in
            var entry = entry
            if let id = known.first(where: entry.announcement.isFrom) { entry.deviceID = id }
            return entry
        }
        let before = found
        let kept = before.compactMap { old in now.first { $0.announcement == old.announcement } }
        let new = now.filter { entry in !before.contains { $0.announcement == entry.announcement } }
        found = kept + new

        for lost in Set(before.map(\.deviceID)).subtracting(now.map(\.deviceID)) {
            guard let entry = before.last(where: { $0.deviceID == lost }) else { continue }
            Self.log.info("lost \(lost, privacy: .private(mask: .hash))")
            delegate?.didLose(peer: Peer(displayName: entry.name, deviceID: lost))
        }
        let changed = new + kept.filter { !before.contains($0) }
        for id in Set(changed.map(\.deviceID)) { report(id) }
    }

    private func report(_ id: UUID) {
        guard let entry = found.last(where: { $0.deviceID == id }) else { return }
        Self.log.info("found \(id, privacy: .private(mask: .hash))")
        delegate?.didDiscover(peer: Peer(displayName: entry.name, deviceID: id))
    }

    /// The device with this ID proved its key. If it was listed as a stranger,
    /// it's known by its real ID from here on.
    private func identify(_ id: UUID) {
        met.insert(id)
        for index in found.indices where found[index].deviceID != id && found[index].announcement.isFrom(id) {
            let stranger = Peer(displayName: found[index].name, deviceID: found[index].deviceID)
            let known = Peer(displayName: found[index].name, deviceID: id)
            found[index].deviceID = id
            if let link = links.removeValue(forKey: stranger.id) {
                link.peer = known
                links[known.id] = link
            }
            delegate?.didIdentify(stranger, as: known)
        }
    }

    /// Whoever answers at `announcement` isn't the device it's made for.
    private func exclude(_ announcement: DeviceAnnouncement) {
        impostors.insert(announcement)
        devicesFound(found)
    }

    /// The browser reports changes by itself for as long as it runs, so what it
    /// lists now is what's nearby.
    public func refreshDiscovery() {
        for id in Set(found.map(\.deviceID)) { report(id) }
    }

    // MARK: - Asking

    public func connect(to peer: Peer, isReconnect: Bool) {
        if let link = links[peer.id] {
            if link.phase == .asking {
                // They asked in the meantime: that settles it for both.
                acceptInvitation(from: peer)
            }
            // Still connected, which the caller lost track of.
            if link.phase == .connected {
                Task {
                    guard self.links[peer.id] === link, link.phase == .connected else { return }
                    self.delegate?.didConnect(peer: link.peer)
                }
            }
            return
        }
        guard let entry = found.last(where: { $0.deviceID == peer.deviceID }), let certificate else {
            Self.log.warning("connect — not nearby")
            Task { self.delegate?.didDisconnect(peer: peer) }
            return
        }
        Self.log.info("connect — isReconnect=\(isReconnect)")
        let link = PeerLink(peer: peer, phase: .dialing)
        link.announcement = entry.announcement
        link.isReconnect = isReconnect
        links[peer.id] = link
        let connection = NetworkConnection(to: entry.endpoint, using: PeerChannel.parameters(certificate))
            .onStateUpdate { _, state in Self.log.info("connection \(String(describing: state), privacy: .public)") }
            .start()
        link.attach(connection)
        link.run(Task { [weak self] in
            guard let self else { return }
            do {
                let control = try await connection.openStream()
                try await PeerChannel.send(.hello(PeerIntroduction(name: displayName), isReconnect: isReconnect), on: control)
                link.startWriting(on: control)
                link.run(Task { [weak self] in await self?.receiveStreams(of: link, over: connection) })
                try await converse(on: control, over: connection, with: link)
            } catch {
                Self.log.info("link ended: \(String(describing: error), privacy: .public)")
            }
            ended(link)
        })
        link.run(Task { [weak self, requestTimeout] in
            try? await Task.sleep(for: requestTimeout)
            guard !Task.isCancelled, link.phase == .dialing else { return }
            Self.log.info("no answer in time")
            self?.ended(link)
        })
    }

    public func cancelConnection(to peer: Peer) {
        Self.log.info("cancelConnection")
        // Forgotten first, so its end isn't taken for an answer. If they
        // accepted a moment ago, this also breaks that connection.
        guard let link = links.removeValue(forKey: peer.id) else { return }
        forgetToken(of: link)
        link.close(saying: .cancelled)
    }

    // MARK: - Being asked

    private func serve(_ connection: PeerChannel.Connection) async {
        let endpoint = connection.remoteEndpoint
        guard strangers.add(endpoint) else {
            Self.log.warning("too many requests — refusing one")
            return
        }
        let link = PeerLink(peer: Peer(displayName: ""), phase: .asking, connection: connection)
        link.run(Task { [weak self] in await self?.receiveStreams(of: link, over: connection) })
        link.run(Task { [weak self] in
            // Someone who connects has to say who they are.
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, link.peer.deviceID == nil else { return }
            self?.ended(link)
        })
        _ = await link.isAccepted()
        strangers.remove(endpoint)
        // The connection lives as long as this call.
        await link.waitUntilShut()
    }

    public func acceptInvitation(from peer: Peer) {
        guard let link = links[peer.id], link.phase == .asking else {
            // They left while the prompt was up.
            Self.log.info("acceptInvitation — nobody is asking anymore")
            Task { self.delegate?.didDisconnect(peer: peer) }
            return
        }
        link.post(.accepted(PeerIntroduction(name: displayName)))
        connected(link)
    }

    public func declineInvitation(from peer: Peer) {
        guard let link = links[peer.id], link.phase == .asking else { return }
        links.removeValue(forKey: peer.id)
        link.close(saying: .declined)
    }

    /// Someone introduced themselves. Returns false to hang up.
    private func received(hello introduction: PeerIntroduction, isReconnect: Bool, key: String, on link: PeerLink) -> Bool {
        let name = PeerMessage.cleanName(introduction.name)
        guard let deviceID = UUID(deviceKey: key), deviceID != self.deviceID, !name.isEmpty else { return false }
        identify(deviceID)
        link.peer = Peer(displayName: name, deviceID: deviceID, keyFingerprint: key)
        link.introduction = introduction
        if let current = links[link.peer.id] {
            switch current.phase {
            case .dialing:
                // Both asked at the same moment, so both want this. The two
                // sides keep the same one of the two connections.
                guard self.deviceID.uuidString < deviceID.uuidString else { return true }
                current.shut()
                links[link.peer.id] = link
                link.post(.accepted(PeerIntroduction(name: displayName)))
                connected(link)
                return true
            case .asking:
                current.shut()
            case .connected:
                // It restarted without saying goodbye.
                links.removeValue(forKey: link.peer.id)
                forgetToken(of: current)
                current.shut()
                delegate?.didDisconnect(peer: current.peer)
            case .closed:
                break
            }
        }
        links[link.peer.id] = link
        Self.log.info("asked to connect — isReconnect=\(isReconnect)")
        if isReconnect {
            delegate?.didReceiveReconnectInvitation(from: link.peer)
        } else {
            delegate?.didReceiveInvitation(from: link.peer)
        }
        return true
    }

    // MARK: - Connected

    private func connected(_ link: PeerLink) {
        link.markConnected()
        if let id = link.peer.deviceID { link.post(.uploadToken(uploadAuthorizer.issueToken(for: id, name: link.peer.displayName))) }
        let peer = link.peer
        // Later, so it never arrives inside the call that caused it.
        Task {
            guard self.links[peer.id] === link else { return }
            self.delegate?.didConnect(peer: peer)
        }
    }

    public func disconnect(from peer: Peer) {
        Self.log.info("disconnect")
        guard let link = links.removeValue(forKey: peer.id) else { return }
        forgetToken(of: link)
        hangUp(link)
        Task { self.delegate?.didDisconnect(peer: peer) }
    }

    private func hangUp(_ link: PeerLink) {
        switch link.phase {
        case .dialing: link.close(saying: .cancelled)
        case .asking: link.close(saying: .declined)
        case .connected, .closed: link.close(saying: .bye)
        }
    }

    private func forgetToken(of link: PeerLink) {
        if let id = link.peer.deviceID { uploadAuthorizer.revoke(peerDeviceID: id) }
    }

    /// The link is over, from their side or because the network went.
    private func ended(_ link: PeerLink) {
        let phase = link.phase
        link.shut()
        guard links[link.peer.id] === link else { return }
        links.removeValue(forKey: link.peer.id)
        switch phase {
        case .asking:
            delegate?.didCancelInvitation(from: link.peer)
        case .dialing, .connected, .closed:
            forgetToken(of: link)
            delegate?.didDisconnect(peer: link.peer)
        }
    }

    public func send(text: String, to peer: Peer) { post(.text(text), to: peer) }
    public func sendContact(data: Data, to peer: Peer) { post(.contact(data), to: peer) }
    public func sendPing(to peer: Peer) { post(.ping, to: peer) }
    public func sendPong(to peer: Peer) { post(.pong, to: peer) }

    // MARK: - Comparing keys

    public func compareKeys(with peer: Peer) {
        guard let link = links[peer.id], link.phase == .connected else { return }
        let nonce = KeyComparison.makeNonce()
        link.comparison = .asked(nonce: nonce)
        link.post(.compareKeys(commitment: KeyComparison.commitment(to: nonce, askingKey: fingerprint)))
    }

    private var fingerprint: String { certificate?.fingerprint ?? "" }

    public func answerComparison(_ matches: Bool, to peer: Peer) {
        if !matches { links[peer.id]?.comparison = nil }
        post(.keysMatch(matches), to: peer)
    }

    static let maxComparisonsAnswered = 10

    private func received(commitment: Data, on link: PeerLink) {
        if case .asked = link.comparison, let id = link.peer.deviceID, deviceID.uuidString < id.uuidString {
            // Both asked at once. By the same rule, the other device answers
            // our question and drops its own.
            return
        }
        // The person here sees nothing until the other number arrives, so a
        // device in between could start over again and again until it finds a
        // code that fits. A few tries among a million codes don't help it.
        guard let key = link.peer.keyFingerprint, comparisonsAnswered[key, default: 0] < Self.maxComparisonsAnswered else {
            Self.log.warning("too many comparisons — refusing")
            link.comparison = nil
            link.post(.keysMatch(false))
            return
        }
        comparisonsAnswered[key, default: 0] += 1
        let nonce = KeyComparison.makeNonce()
        link.comparison = .answered(nonce: nonce, commitment: commitment)
        link.post(.keyNonce(nonce))
    }

    private func received(nonce: Data, on link: PeerLink) {
        guard let comparison = link.comparison, let key = link.peer.keyFingerprint else { return }
        // Each number counts once: a second one would be a second try.
        link.comparison = nil
        guard nonce.count == KeyComparison.nonceLength else { return }
        switch comparison {
        case .asked(let own):
            link.post(.keyNonce(own))
            delegate?.didCompareKeys(with: link.peer, code: KeyComparison.code(
                askingKey: fingerprint, answeringKey: key, askingNonce: own, answeringNonce: nonce))
        case .answered(let own, let commitment):
            guard KeyComparison.commitment(to: nonce, askingKey: key) == commitment else {
                Self.log.warning("the number doesn't fit what was promised — refusing")
                link.post(.keysMatch(false))
                delegate?.didAnswerComparison(false, from: link.peer)
                return
            }
            delegate?.didCompareKeys(with: link.peer, code: KeyComparison.code(
                askingKey: key, answeringKey: fingerprint, askingNonce: nonce, answeringNonce: own))
        }
    }

    private func post(_ message: PeerMessage, to peer: Peer) {
        guard let link = links[peer.id], link.phase == .connected else {
            Self.log.warning("nothing sent — not connected")
            return
        }
        link.post(message)
    }

    /// Hangs up on whoever answered in `link.peer`'s place, and looks whether
    /// the device itself is announced too.
    private func refuse(_ link: PeerLink) {
        guard links[link.peer.id] === link, let announcement = link.announcement else { return }
        let peer = link.peer
        if found.contains(where: { $0.deviceID == peer.deviceID && $0.announcement != announcement }) {
            links.removeValue(forKey: peer.id)
            link.shut()
            exclude(announcement)
            connect(to: peer, isReconnect: link.isReconnect)
        } else {
            exclude(announcement)
        }
    }

    // MARK: - Receiving

    /// Handles the control stream until the link ends.
    private func converse(on control: PeerChannel.Stream, over connection: PeerChannel.Connection, with link: PeerLink) async throws {
        while !link.isShut {
            let message = try await PeerChannel.receive(on: control) {
                await link.phase == .connected ? PeerMessage.maxBytes : PeerMessage.maxBytesBeforeAccepting
            }
            guard let message else { continue }
            guard try handle(message, over: connection, on: link) else { return }
        }
    }

    /// Returns false when the conversation is over.
    private func handle(_ message: PeerMessage, over connection: PeerChannel.Connection, on link: PeerLink) throws -> Bool {
        switch (link.phase, message) {
        case (.connected, .bye):
            if links[link.peer.id] === link { delegate?.didSayGoodbye(peer: link.peer) }
            return false
        case (_, .declined), (_, .cancelled), (_, .bye):
            return false

        case (.dialing, .accepted(let introduction)):
            let key = try PeerChannel.keyFingerprint(of: connection)
            guard let id = UUID(deviceKey: key), let announcement = link.announcement, announcement.isFrom(id) else {
                Self.log.warning("someone else answered — refusing")
                refuse(link)
                return false
            }
            identify(id)
            link.introduction = introduction
            let clean = PeerMessage.cleanName(introduction.name)
            link.peer = Peer(displayName: clean.isEmpty ? link.peer.displayName : clean, deviceID: id, keyFingerprint: key)
            connected(link)

        case (.connected, .renamed(let name)):
            let clean = PeerMessage.cleanName(name)
            guard !clean.isEmpty, let id = link.peer.deviceID else { break }
            link.peer = Peer(displayName: clean, deviceID: id, keyFingerprint: link.peer.keyFingerprint)
            uploadAuthorizer.rename(id, to: clean)
            delegate?.didDiscover(peer: link.peer)

        case (.connected, .text(let text)):
            delegate?.didReceive(message: TransferMessage(senderName: link.peer.displayName, text: text))
        case (.connected, .contact(let data)):
            delegate?.didReceiveContact(data: data, from: link.peer)
        case (.connected, .ping):
            delegate?.didReceivePing(from: link.peer)
        case (.connected, .pong):
            delegate?.didReceivePong(from: link.peer)
        case (.connected, .uploadToken(let token)):
            if let id = link.peer.deviceID, let key = link.peer.keyFingerprint {
                uploadAuthorizer.storeOutboundPass(UploadPass(
                    token: token, serverKey: key, takesLateChecksum: link.introduction?.has(.lateChecksum)), for: id)
                delegate?.didBecomeReadyForUploads(peer: link.peer)
            }
        case (.connected, .abandoned(let transferID)):
            delegate?.didAbandonTransfer(transferID: transferID, from: link.peer)
        case (.connected, .received(let itemKey, let bytes)):
            if let file = link.outgoing[itemKey] {
                file.progress.completedUnitCount = file.delivery.received(bytes, of: file.progress.totalUnitCount)
            } else {
                delegate?.didReportReceived(bytes, ofItem: itemKey, from: link.peer)
            }

        case (.connected, .compareKeys(let commitment)):
            received(commitment: commitment, on: link)
        case (.connected, .keyNonce(let nonce)):
            received(nonce: nonce, on: link)
        case (.connected, .keysMatch(let matches)):
            if !matches { link.comparison = nil }
            delegate?.didAnswerComparison(matches, from: link.peer)

        default:
            // Not now, or not on this stream.
            break
        }
        return true
    }

    /// Takes the streams the other side opens: the control stream of a link it
    /// asked for, and files.
    private func receiveStreams(of link: PeerLink, over connection: PeerChannel.Connection) async {
        try? await connection.inboundStreams { [weak self] stream in
            // An error thrown from here would end the whole connection, and a
            // cancelled file is no reason for that.
            do { try await self?.handle(stream, over: connection, on: link) } catch {
                Self.log.info("stream ended: \(String(describing: error), privacy: .public)")
            }
        }
        ended(link)
    }

    private func handle(_ stream: PeerChannel.Stream, over connection: PeerChannel.Connection, on link: PeerLink) async throws {
        switch try await PeerChannel.receive(on: stream, limit: { PeerMessage.maxBytesBeforeAccepting }) {
        case .hello(let introduction, let isReconnect):
            // Only the first one counts, and only on a link they opened.
            guard link.phase == .asking, link.peer.deviceID == nil else { return }
            defer { ended(link) }
            let key = try PeerChannel.keyFingerprint(of: connection)
            link.startWriting(on: stream)
            guard received(hello: introduction, isReconnect: isReconnect, key: key, on: link) else { return }
            try await converse(on: stream, over: connection, with: link)
        case .file(let header):
            guard await link.isAccepted() else { return }
            try await receive(header, on: stream, from: link)
        default:
            break
        }
    }

    public var isReceiving: Bool { filesArriving > 0 }

    /// These files stop when the app is suspended, which a locked screen does.
    private func updateScreen() { keepScreenOn(filesArriving + filesLeaving > 0) }

    private func receive(_ header: PeerFileHeader, on stream: PeerChannel.Stream, from link: PeerLink) async throws {
        guard let item = header.item else {
            Self.log.warning("file refused — bad header")
            return
        }
        guard let claim = room.claim(header.bytes) else {
            Self.log.warning("file refused — not enough free space")
            return
        }
        filesArriving += 1
        defer { filesArriving -= 1 }
        // A Live Photo's video belongs to its photo, which announces the batch.
        if item.kind != .livePhotoVideo, link.announcedTransfers.insert(item.transferID).inserted {
            switch item.payload {
            case .media: delegate?.didStartReceivingMedia(transferID: item.transferID, totalCount: item.total, from: link.peer)
            case .file: delegate?.didStartReceivingFile(transferID: item.transferID, totalCount: item.total, from: link.peer)
            }
        }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("peer_recv_\(UUID().uuidString).\(item.fileExtension)")
        try await PeerChannel.store(header.bytes, from: stream, at: url, claim: claim) { link.post(.received(itemKey: item.itemKey, bytes: $0)) }
        // Told before it's shown: the sender counts it as delivered from here.
        try? await PeerChannel.send(.fileStored, on: stream)
        switch item.payload {
        case .media:
            delegate?.didReceiveMediaItem(
                transferID: item.transferID, index: item.index, totalCount: item.total,
                at: url, kind: item.kind, fileName: item.fileName, from: link.peer
            )
        case .file:
            delegate?.didReceiveFile(
                transferID: item.transferID, index: item.index, totalCount: item.total,
                at: url, name: item.fileName ?? "file", from: link.peer
            )
        }
    }
}

// MARK: - Sending files

extension NetworkNearbyService: DirectBatchSending {
    public func sendMedia(
        _ files: [MediaFileToSend], to peer: Peer,
        onItemCompleted: @escaping @MainActor (Result<Void, TransferSendError>) -> Void
    ) -> [Progress] {
        sendMedia(files, to: peer, transferID: Self.newTransferID(), onItemCompleted: onItemCompleted)
    }

    public func sendFiles(
        _ files: [FileToSend], to peer: Peer,
        onItemCompleted: @escaping @MainActor (Result<Void, TransferSendError>) -> Void
    ) -> [Progress] {
        sendFiles(files, to: peer, transferID: Self.newTransferID(), onItemCompleted: onItemCompleted)
    }

    public func sendMedia(
        _ files: [MediaFileToSend], to peer: Peer, transferID: String,
        onItemCompleted: @escaping @MainActor (Result<Void, TransferSendError>) -> Void
    ) -> [Progress] {
        send(files.map { file in
            let ext = file.url.pathExtension.lowercased()
            return (file.url, IncomingTransferItemInfo(
                transferID: transferID, index: file.logicalIndex, total: file.logicalTotal,
                payload: .media, kind: file.kind, fileName: file.suggestedName,
                fileExtension: ext.isEmpty ? (file.kind == .livePhotoVideo ? "mov" : "jpg") : ext
            ))
        }, transferID: transferID, to: peer, onItemCompleted: onItemCompleted)
    }

    public func sendFiles(
        _ files: [FileToSend], to peer: Peer, transferID: String,
        onItemCompleted: @escaping @MainActor (Result<Void, TransferSendError>) -> Void
    ) -> [Progress] {
        send(files.map { file in
            let ext = file.url.pathExtension.lowercased()
            return (file.url, IncomingTransferItemInfo(
                transferID: transferID, index: file.index, total: file.total,
                payload: .file, kind: .regular, fileName: file.name, fileExtension: ext.isEmpty ? "bin" : ext
            ))
        }, transferID: transferID, to: peer, onItemCompleted: onItemCompleted)
    }

    public func abandonTransfer(_ transferID: String, to peer: Peer) {
        post(.abandoned(transferID: transferID), to: peer)
    }

    public func reportReceived(_ bytes: Int64, ofItem itemKey: String, to peer: Peer) {
        guard let link = links[peer.id], link.phase == .connected else { return }
        link.post(.received(itemKey: itemKey, bytes: bytes))
    }

    private static func newTransferID() -> String { UUID().uuidString.replacingOccurrences(of: "-", with: "") }

    /// Sends a batch, a few files at a time. Every file ends in exactly one
    /// `onItemCompleted`; if any failed, the other side is told to drop the
    /// batch rather than wait for the rest.
    private func send(
        _ files: [(url: URL, item: IncomingTransferItemInfo)], transferID: String, to peer: Peer,
        onItemCompleted: @escaping @MainActor (Result<Void, TransferSendError>) -> Void
    ) -> [Progress] {
        guard let link = links[peer.id], link.phase == .connected, let connection = link.connection else { return [] }
        let turns = AsyncTurns(Self.filesAtOnce)
        var remaining = files.count, anyFailed = false
        return files.map { file in
            let bytes = (try? FileManager.default.attributesOfItem(atPath: file.url.path)[.size] as? Int64) ?? nil
            let progress = Progress(totalUnitCount: max(1, bytes ?? 0))
            filesLeaving += 1
            let task = Task { [weak self] in
                defer { self?.filesLeaving -= 1 }
                let result: Result<Void, TransferSendError>
                do {
                    guard let bytes else { throw CocoaError(.fileNoSuchFile) }
                    try await turns.take()
                    defer { turns.give() }
                    let outgoing = PeerLink.OutgoingFile(progress)
                    link.outgoing[file.item.itemKey] = outgoing
                    defer { link.outgoing[file.item.itemKey] = nil }
                    try await PeerChannel.send(file.url, header: PeerFileHeader(file.item, bytes: bytes), over: connection) { sent in
                        if let shown = outgoing.delivery.sent(sent) { progress.completedUnitCount = shown }
                    }
                    progress.completedUnitCount = progress.totalUnitCount
                    result = .success(())
                } catch {
                    Self.log.error("file not sent: \(String(describing: error), privacy: .public)")
                    result = .failure(
                        progress.isCancelled ? .cancelled
                            : error is CocoaError ? .sourceFileMissing
                            : .directFailed(String(describing: error)))
                    anyFailed = true
                }
                remaining -= 1
                if remaining == 0, anyFailed { self?.abandonTransfer(transferID, to: peer) }
                onItemCompleted(result)
            }
            progress.cancellationHandler = { task.cancel() }
            link.run(task)
            return progress
        }
    }
}

/// Lets a fixed number of tasks through at a time, in order.
@MainActor
private final class AsyncTurns {
    private var free: Int
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(_ count: Int) { free = count }

    func take() async throws {
        if free > 0 { free -= 1 } else { await withCheckedContinuation { waiting.append($0) } }
        if Task.isCancelled {
            give()
            throw CancellationError()
        }
    }

    func give() {
        if waiting.isEmpty { free += 1 } else { waiting.removeFirst().resume() }
    }
}
