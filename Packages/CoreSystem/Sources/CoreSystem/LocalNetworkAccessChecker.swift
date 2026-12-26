import CoreSystemInterfaces
import Foundation
import Network
import OSLog

/// Probes local network access via self-discovery: advertises a throwaway
/// Bonjour service and checks whether our own browser sees it come back.
/// This is the standard workaround for the missing authorization-status API —
/// see `LocalNetworkAccessGate`.
///
/// `serviceType` must be listed in the app's `NSBonjourServices`; the app's own
/// type will do. The probe's instance name starts with "lnp-", so discovery
/// running alongside can tell it from a real service.
@MainActor
public final class LocalNetworkAccessChecker: LocalNetworkAccessGate {
    nonisolated private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Core", category: "LocalNetworkAccess")

    private let serviceType: String
    private var listener: NWListener?
    private var browser: NWBrowser?
    private var timeoutTask: Task<Void, Never>?
    private var probeName: String?
    private var completion: ((Bool) -> Void)?

    public init(serviceType: String) {
        self.serviceType = serviceType
    }

    public func check(timeout: TimeInterval, onResult: @escaping (Bool) -> Void) {
        stop()
        let probeName = "lnp-\(UUID().uuidString)"
        self.probeName = probeName
        self.completion = onResult

        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        guard let listener = try? NWListener(using: parameters) else {
            Self.log.error("failed to create probe listener")
            finish(false)
            return
        }
        listener.service = NWListener.Service(
            name: probeName, type: serviceType, txtRecord: NWTXTRecord()
        )
        listener.newConnectionHandler = { $0.cancel() }
        listener.stateUpdateHandler = { [weak self] state in
            if case .failed(let error) = state {
                Self.log.warning("probe listener failed: \(error.localizedDescription, privacy: .public)")
                Task { @MainActor in self?.finish(false) }
            }
        }
        listener.start(queue: .main)
        self.listener = listener

        let browser = NWBrowser(for: .bonjour(type: serviceType, domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            Task { @MainActor [weak self] in self?.handleBrowseResults(results) }
        }
        browser.start(queue: .main)
        self.browser = browser

        timeoutTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(timeout))
            guard !Task.isCancelled else { return }
            self?.finish(false)
        }
    }

    public func stop() {
        listener?.cancel()
        listener = nil
        browser?.cancel()
        browser = nil
        timeoutTask?.cancel()
        timeoutTask = nil
        probeName = nil
        completion = nil
    }

    private func handleBrowseResults(_ results: Set<NWBrowser.Result>) {
        guard let probeName else { return }
        let foundSelf = results.contains { result in
            if case .service(let name, _, _, _) = result.endpoint { return name == probeName }
            return false
        }
        if foundSelf { finish(true) }
    }

    private func finish(_ result: Bool) {
        guard let completion else { return }
        self.completion = nil
        stop()
        completion(result)
    }
}
