import CoreNetworking
import Domain
import Foundation
import Network
import OSLog

/// Local-network HTTP server that peers upload media/files to — the receiving
/// half of the hybrid data plane.
///
/// Listens on a dynamic TCP port and advertises it over Bonjour as
/// `_ftdata._tcp` under a `DeviceAnnouncement`, by which
/// `BonjourPeerEndpointResolver` recognises it on a device that knows this one.
/// Advertises only between `start()`/`stop()`,
/// like the connection's own listener.
@MainActor
public final class HTTPFileTransferServer: FileTransferServerGate {
    nonisolated private static let log = Logger(subsystem: "com.qstrnd.FileTransfer", category: "HTTPServer")
    public static let bonjourServiceType = "_ftdata._tcp"

    public weak var delegate: (any FileTransferServerDelegate)?

    private var listener: NWListener?
    /// Also takes uploads over connections, so it can run without a listener.
    private var isRunning = false
    public private(set) var activeReceptionCount = 0
    /// Nil until the server listens.
    public var port: UInt16? { listener?.port?.rawValue }

    // Handlers are registered/removed on the main actor; each handler's own
    // state lives on its connection queue.
    private var handlerRefs: [ObjectIdentifier: HTTPConnectionHandler] = [:]
    private let store: PartialTransferStore
    private let defaults: UserDefaults?
    private static let portKey = "transferServerPort"
    private static let plainPortKey = "transferServerPlainPort"
    private let authorizer: any UploadAuthorizing
    private let certificate: () -> DeviceCertificate?
    /// Tests put something in between, to stop an upload at a certain byte.
    var wrapConnection: (any UploadConnection) -> any UploadConnection = { $0 }

    /// - Parameter defaults: remembers the port. An upload the sender's system is
    ///   still trying finds the server again when it comes back at the same one.
    public init(
        authorizer: any UploadAuthorizing = UploadTokenAuthorizer.shared, certificate: @autoclosure @escaping () -> DeviceCertificate? = .device,
        store: PartialTransferStore = .shared, defaults: UserDefaults? = nil
    ) {
        self.store = store
        self.defaults = defaults
        self.certificate = certificate
        self.authorizer = authorizer
    }

    /// HTTPS with the key this device also proves on its connections, which is
    /// how a sender knows it's uploading to the right one. Who may upload is
    /// decided by the token.
    public nonisolated static func parameters(_ certificate: DeviceCertificate) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_local_identity(tls.securityProtocolOptions, sec_identity_create(certificate.identity)!)
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv13)
        let parameters = NWParameters(tls: tls)
        parameters.allowLocalEndpointReuse = true
        // Never reachable from the internet side of the phone.
        parameters.prohibitedInterfaceTypes = [.cellular]
        return parameters
    }

    /// The same without encryption, for senders that got `plainPort`.
    nonisolated static func plainParameters() -> NWParameters {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.prohibitedInterfaceTypes = [.cellular]
        return parameters
    }

    // MARK: - FileTransferServerGate

    public func start() {
        guard !isRunning, let certificate = certificate() else { return }
        isRunning = true
        store.removeExpired()
        listen(on: usualPort(Self.portKey), with: certificate)
        listenPlainly(on: usualPort(Self.plainPortKey))
        // Arrived in full just before the app was ended.
        for items in store.takeLeftOver() {
            guard let first = items.first else { continue }
            Task { announce(first.info, from: first.sender, earlier: items) }
        }
    }

    private func usualPort(_ key: String) -> NWEndpoint.Port? {
        (defaults?.integer(forKey: key)).flatMap(UInt16.init(exactly:)).flatMap { $0 > 0 ? NWEndpoint.Port(rawValue: $0) : nil }
    }

    private func listen(on usualPort: NWEndpoint.Port?, with certificate: DeviceCertificate) {
        let parameters = Self.parameters(certificate)
        guard let listener = try? usualPort.map({ try NWListener(using: parameters, on: $0) }) ?? NWListener(using: parameters) else {
            Self.log.error("failed to create NWListener")
            return
        }

        listener.service = NWListener.Service(
            name: DeviceAnnouncement(of: certificate.deviceID).instance, type: Self.bonjourServiceType)

        listener.stateUpdateHandler = { [weak self, weak listener] state in
            switch state {
            case .ready:
                let port = listener?.port?.rawValue ?? 0
                Self.log.info("listener ready on port \(port)")
                Task { @MainActor in self?.defaults?.set(Int(port), forKey: Self.portKey) }
            case .failed(let error):
                Self.log.error("listener failed: \(error.localizedDescription, privacy: .public)")
                // Someone else has the port now: any other will do.
                guard usualPort != nil else { return }
                Task { @MainActor in
                    guard let self, let listener, self.listener === listener else { return }
                    listener.cancel()
                    self.listen(on: nil, with: certificate)
                }
            default:
                break
            }
        }

        listener.newConnectionHandler = { [weak self] connection in
            Task { @MainActor [weak self] in
                self?.accept(connection)
            }
        }

        listener.start(queue: .main)
        self.listener = listener
        Self.log.info("server starting")
    }

    // MARK: - Without encryption

    public var takesPlainUploads = false {
        didSet {
            guard takesPlainUploads != oldValue else { return }
            if takesPlainUploads { listenPlainly(on: usualPort(Self.plainPortKey)) } else { stopListeningPlainly() }
        }
    }
    public var onPlainPort: (@MainActor (UInt16?) -> Void)?
    private var plainListener: NWListener?
    private var openPlain: [NWConnection] = []
    /// Nil while it doesn't listen.
    private(set) var plainPort: UInt16? { didSet { if plainPort != oldValue { onPlainPort?(plainPort) } } }

    /// Not announced on the network: connected devices are told the port.
    private func listenPlainly(on usualPort: NWEndpoint.Port?) {
        guard isRunning, takesPlainUploads, plainListener == nil else { return }
        guard let listener = try? usualPort.map({ try NWListener(using: Self.plainParameters(), on: $0) }) ?? NWListener(using: Self.plainParameters()) else {
            Self.log.error("no unencrypted listener — files stay encrypted")
            return
        }
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            Task { @MainActor in
                guard let self, let listener, self.plainListener === listener else { return }
                switch state {
                case .ready:
                    self.plainPort = listener.port?.rawValue
                    self.defaults?.set(Int(self.plainPort ?? 0), forKey: Self.plainPortKey)
                case .failed:
                    self.stopListeningPlainly()
                    // Someone else has the port now: any other will do.
                    if usualPort != nil { self.listenPlainly(on: nil) }
                default: break
                }
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            Task { @MainActor [weak self] in self?.accept(connection, isEncrypted: false) }
        }
        listener.start(queue: .main)
        plainListener = listener
    }

    /// What's arriving breaks off; the sender goes on with the rest, encrypted.
    private func stopListeningPlainly() {
        plainPort = nil
        plainListener?.cancel()
        plainListener = nil
        openPlain.forEach { $0.cancel() }
        openPlain = []
    }

    public func stop() {
        guard isRunning || !handlerRefs.isEmpty else { return }
        isRunning = false
        Self.log.info("server stopping — cancelling \(self.handlerRefs.count) connection(s)")
        listener?.cancel()
        listener = nil
        stopListeningPlainly()
        for handler in handlerRefs.values { handler.cancel() }
        handlerRefs.removeAll()
        bodyStartedIDs.removeAll()
        expected.removeAll()
        setActiveReceptions(0)
    }

    // MARK: - Unfinished batches

    /// Unfinished batches whose next upload can be expected any moment, by ID,
    /// with what ends the wait.
    private var expected: [String: Task<Void, Never>] = [:]
    /// Longer than a sender waits between two attempts.
    private static let expectNextFor: Duration = .seconds(20)

    public var isBusy: Bool { activeReceptionCount > 0 || !expected.isEmpty }

    private func expectMore(of transferID: String) {
        expected[transferID]?.cancel()
        expected[transferID] = Task { [weak self] in
            try? await Task.sleep(for: Self.expectNextFor)
            guard !Task.isCancelled else { return }
            self?.expectNoMore(of: transferID)
        }
    }

    private func expectNoMore(of transferID: String) {
        guard let wait = expected.removeValue(forKey: transferID) else { return }
        wait.cancel()
        delegate?.serverReceptionActivityChanged()
    }

    public func discard(transferID: String, from senderID: UUID) {
        store.discard(transferID, from: senderID)
        expectNoMore(of: transferID)
    }

    public func setAside(transferID: String) -> Bool {
        expectNoMore(of: transferID)
        return store.setAside(transferID)
    }

    public func requireNewToken(from senderID: UUID) {
        store.forgetTokens(of: senderID)
        for handler in handlerRefs.values { handler.cancel(from: senderID) }
    }

    // MARK: - Connections

    /// A sender uses up to 12, and a few more for questions.
    private var limit = ConnectionLimit(total: 128, perHost: 32)
    /// Those that count. Longer than their handlers: a refused one lingers.
    private var open: [NWConnection] = []

    private func forgetClosed() {
        openPlain.removeAll { $0.state == .cancelled }
        open.removeAll { connection in
            switch connection.state {
            case .cancelled, .failed: limit.remove(connection.endpoint)
            default: return false
            }
            return true
        }
    }

    private func accept(_ connection: NWConnection, isEncrypted: Bool = true) {
        forgetClosed()
        guard (isEncrypted ? listener : plainListener) != nil, limit.add(connection.endpoint) else {
            Self.log.warning("too many connections — refusing one")
            return connection.cancel()
        }
        open.append(connection)
        if !isEncrypted { openPlain.append(connection) }
        receive(ServerUploadConnection(connection, isEncrypted: isEncrypted))
    }

    public func receive(_ connection: any UploadConnection) {
        guard isRunning else { return connection.cancel() }
        let queue = DispatchQueue(label: "com.qstrnd.FileTransfer.http-conn")
        let handler = HTTPConnectionHandler(
            connection: wrapConnection(connection),
            queue: queue,
            store: store,
            authorizer: authorizer,
            onBodyStart: { [weak self] started, item, sender, earlier in
                Task { @MainActor [weak self] in
                    self?.handlerBodyStarted(started, item: item, sender: sender, earlier: earlier)
                }
            },
            onProgress: { [weak self] item, sender, bytes, size in
                Task { @MainActor [weak self] in
                    self?.delegate?.serverIsReceiving(
                        item: item, bytes: bytes, of: size, from: Peer(displayName: sender.displayName, deviceID: sender.deviceID))
                }
            },
            onNext: { [weak self] next in
                Task { @MainActor [weak self] in
                    guard let self, isRunning else { return next.cancel() }
                    handlerRefs[ObjectIdentifier(next)] = next
                }
            },
            onFinish: { [weak self] finished, outcome in
                Task { @MainActor [weak self] in
                    self?.handlerFinished(finished, outcome: outcome)
                }
            }
        )
        handlerRefs[ObjectIdentifier(handler)] = handler
        handler.start()
    }

    /// Handlers whose body phase began (in-flight count was incremented for them).
    private var bodyStartedIDs: Set<ObjectIdentifier> = []

    private func handlerBodyStarted(
        _ handler: HTTPConnectionHandler,
        item: IncomingTransferItemInfo,
        sender: TransferHTTPHeaders.Sender,
        earlier: [PartialTransferStore.Finished]?
    ) {
        let id = ObjectIdentifier(handler)
        // A handler cancelled between its onBodyStart and this hop must not
        // re-increment after its finish already balanced the count.
        guard handlerRefs[id] != nil, bodyStartedIDs.insert(id).inserted else { return }
        setActiveReceptions(activeReceptionCount + 1)
        // Announced at body start — not delivery — so a single large file
        // shows up as an in-progress transfer from its first byte.
        if let earlier { announce(item, from: sender, earlier: earlier) }
    }

    /// Tells of a batch that begins or goes on, and what arrived of it before.
    private func announce(
        _ item: IncomingTransferItemInfo, from sender: TransferHTTPHeaders.Sender, earlier: [PartialTransferStore.Finished]
    ) {
        delegate?.serverDidStartReceiving(item: item, from: Peer(displayName: sender.displayName, deviceID: sender.deviceID))
        for known in earlier { handOver(known.info, at: known.url, from: known.sender) }
    }

    private func handOver(_ item: IncomingTransferItemInfo, at url: URL, from sender: TransferHTTPHeaders.Sender) {
        delegate?.serverDidReceive(item: item, at: url, from: Peer(displayName: sender.displayName, deviceID: sender.deviceID))
        if store.isWhole(item.transferID, from: sender.deviceID) {
            store.finish(item.transferID, from: sender.deviceID)
            expectNoMore(of: item.transferID)
        }
    }

    private func handlerFinished(_ handler: HTTPConnectionHandler, outcome: HTTPConnectionHandler.Outcome) {
        let id = ObjectIdentifier(handler)
        guard handlerRefs.removeValue(forKey: id) != nil else { return }
        let hadBody = bodyStartedIDs.remove(id) != nil

        switch outcome {
        case .delivered(let item, let sender, let url):
            expectMore(of: item.transferID)
            handOver(item, at: url, from: sender)
        case .storedPart(let item, _):
            expectMore(of: item.transferID)
        case .answered:
            break
        case .duplicate(let item):
            Self.log.info("duplicate upload answered 409 for \(item.transferID, privacy: .public)/\(item.index)")
        case .failed(let reason):
            Self.log.warning("reception ended without delivery: \(reason, privacy: .public)")
        case .interrupted(let item, let reason):
            Self.log.warning("reception interrupted: \(reason, privacy: .public)")
            expectMore(of: item.transferID)
        }
        if hadBody { setActiveReceptions(max(0, activeReceptionCount - 1)) }
    }

    private func setActiveReceptions(_ count: Int) {
        guard count != activeReceptionCount else { return }
        activeReceptionCount = count
        delegate?.serverReceptionActivityChanged()
    }
}
