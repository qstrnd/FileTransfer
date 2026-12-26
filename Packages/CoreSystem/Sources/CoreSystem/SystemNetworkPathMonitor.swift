import CoreSystemInterfaces
import Foundation
import Network

/// Wraps `NWPathMonitor` to notify on real network-path transitions, so
/// a screen can recheck local network access exactly when something
/// actually changed instead of on a fixed timer.
@MainActor
public final class SystemNetworkPathMonitor: NetworkPathMonitoring {
    private let monitor = NWPathMonitor()
    public var onChange: (() -> Void)?

    public init() {}

    public func start() {
        monitor.pathUpdateHandler = { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.onChange?()
            }
        }
        monitor.start(queue: .main)
    }

    public func stop() {
        monitor.cancel()
    }
}
