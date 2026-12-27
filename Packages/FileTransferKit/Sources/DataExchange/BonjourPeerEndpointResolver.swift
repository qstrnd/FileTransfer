import Domain
import Foundation
import Network
import OSLog

/// Browses `_ftdata._tcp` and resolves each peer's transfer server to a
/// concrete host:port. The server announces itself with a `DeviceAnnouncement`,
/// which only tells who it is to those who know the device's ID.
///
/// Resolution strategy: a background
/// `URLSessionUploadTask` needs a literal `http://host:port` URL — so when a
/// browse result appears we eagerly open a short-lived probe `NWConnection`
/// to the service endpoint, read the resolved remote host:port off its path
/// on `.ready`, cache it, and cancel the probe. Eager resolution keeps
/// `cachedEndpoint(for:)` warm for the facade's synchronous send path.
@MainActor
public final class BonjourPeerEndpointResolver: PeerEndpointResolving {
    nonisolated private static let log = Logger(subsystem: "com.qstrnd.FileTransfer", category: "EndpointResolver")

    private var browser: NWBrowser?
    private var cache: [DeviceAnnouncement: PeerEndpoint] = [:]
    /// What's announced, kept for on-demand (re-)resolution. In the order it
    /// appeared: a device's previous launch can linger.
    private var services: [(announcement: DeviceAnnouncement, endpoint: NWEndpoint)] = []
    private var probes: [DeviceAnnouncement: NWConnection] = [:]
    private var resolutionWaiters: [DeviceAnnouncement: [CheckedContinuation<PeerEndpoint?, Never>]] = [:]

    private static var parameters: NWParameters {
        let parameters = NWParameters.tcp
        parameters.prohibitedInterfaceTypes = [.cellular]
        return parameters
    }

    /// How long an address may take to answer. One that's out of reach never
    /// says so, and a transfer that waits for it could go another way.
    private let probeTime: Duration

    public init(probeTime: Duration = .seconds(5)) { self.probeTime = probeTime }

    // MARK: - PeerEndpointResolving

    public func start() {
        guard browser == nil else { return }
        let browser = NWBrowser(
            for: .bonjour(type: HTTPFileTransferServer.bonjourServiceType, domain: nil),
            using: Self.parameters
        )
        browser.stateUpdateHandler = { state in
            if case .failed(let error) = state {
                Self.log.error("browser failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            let snapshot = results.map(\.endpoint)
            Task { @MainActor [weak self] in
                self?.browseResultsChanged(snapshot)
            }
        }
        browser.start(queue: .main)
        self.browser = browser
        Self.log.info("browser started")
    }

    public func stop() {
        browser?.cancel()
        browser = nil
        for probe in probes.values { probe.cancel() }
        probes.removeAll()
        cache.removeAll()
        services.removeAll()
        for waiters in resolutionWaiters.values {
            for waiter in waiters { waiter.resume(returning: nil) }
        }
        resolutionWaiters.removeAll()
    }

    private func services(of deviceID: UUID) -> [(announcement: DeviceAnnouncement, endpoint: NWEndpoint)] {
        services.filter { $0.announcement.isFrom(deviceID) }.reversed()
    }

    public func cachedEndpoint(for deviceID: UUID) -> PeerEndpoint? {
        services(of: deviceID).lazy.compactMap { self.cache[$0.announcement] }.first
    }

    public func resolveEndpoint(for deviceID: UUID) async -> PeerEndpoint? {
        if let cached = cachedEndpoint(for: deviceID) { return cached }
        for service in services(of: deviceID) {
            let endpoint = await withCheckedContinuation { continuation in
                resolutionWaiters[service.announcement, default: []].append(continuation)
                resolve(service.announcement, service.endpoint)
            }
            if let endpoint { return endpoint }
        }
        return nil
    }

    public func invalidate(deviceID: UUID) {
        for service in services(of: deviceID) { forget(service.announcement) }
    }

    private func forget(_ announcement: DeviceAnnouncement) {
        cache[announcement] = nil
        probes.removeValue(forKey: announcement)?.cancel()
        // Nobody else would answer them.
        for waiter in resolutionWaiters.removeValue(forKey: announcement) ?? [] { waiter.resume(returning: nil) }
    }

    // MARK: - Browse + resolve

    // Internal for tests.
    func browseResultsChanged(_ endpoints: [NWEndpoint]) {
        var current: [DeviceAnnouncement: NWEndpoint] = [:]
        for endpoint in endpoints {
            guard case .service(let name, _, _, _) = endpoint, let announcement = DeviceAnnouncement(instance: name) else { continue }
            current[announcement] = endpoint
        }

        // Services that vanished: drop cache so sends fall back to the connection and a
        // reappearing service re-resolves (fresh port after listener restart).
        for stale in services where current[stale.announcement] == nil { forget(stale.announcement) }
        services.removeAll { current[$0.announcement] == nil }
        for (announcement, endpoint) in current {
            if !services.contains(where: { $0.announcement == announcement }) { services.append((announcement, endpoint)) }
            if cache[announcement] == nil { resolve(announcement, endpoint) }
        }
    }

    private func resolve(_ announcement: DeviceAnnouncement, _ service: NWEndpoint) {
        guard probes[announcement] == nil else { return } // already resolving

        let probe = NWConnection(to: service, using: Self.parameters)
        probes[announcement] = probe
        probe.stateUpdateHandler = { [weak self, weak probe] state in
            switch state {
            case .ready:
                let remote = probe?.currentPath?.remoteEndpoint
                Task { @MainActor [weak self] in
                    self?.probeCompleted(announcement, remote: remote)
                }
            case .failed(let error):
                Self.log.warning("probe failed: \(error.localizedDescription, privacy: .public)")
                Task { @MainActor [weak self] in
                    self?.probeCompleted(announcement, remote: nil)
                }
            default:
                break
            }
        }
        probe.start(queue: .main)
        Task { [weak self, probeTime] in
            try? await Task.sleep(for: probeTime)
            guard let self, probes[announcement] === probe else { return }
            Self.log.warning("probe got no answer")
            probeCompleted(announcement, remote: nil)
        }
    }

    private func probeCompleted(_ announcement: DeviceAnnouncement, remote: NWEndpoint?) {
        probes.removeValue(forKey: announcement)?.cancel()

        var endpoint: PeerEndpoint?
        if case .hostPort(let host, let port) = remote {
            let hostString: String
            switch host {
            case .ipv4(let address): hostString = "\(address)"
            case .ipv6(let address): hostString = "\(address)"
            case .name(let name, _): hostString = name
            @unknown default:        hostString = "\(host)"
            }
            // NWEndpoint.Host's description can carry an interface suffix
            // (e.g. "192.168.1.5%en0"); keep it — PeerEndpoint.baseURL deals with it.
            endpoint = PeerEndpoint(host: hostString, port: port.rawValue)
        }

        if let endpoint {
            Self.log.info("resolved a server → \(endpoint.host, privacy: .private):\(endpoint.port)")
            cache[announcement] = endpoint
        }
        for waiter in resolutionWaiters.removeValue(forKey: announcement) ?? [] {
            waiter.resume(returning: endpoint)
        }
    }
}
