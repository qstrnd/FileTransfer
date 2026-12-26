import CoreSystemInterfaces
import Domain
import Foundation
import Observation

/// The devices this one has connected to, and which of them are trusted.
@Observable
public final class KnownDevicesViewModel {
    /// Latest connection first.
    private(set) var records: [ConnectionRecord] = []
    private(set) var trusted: Set<UUID> = []
    public var isOpen = false { didSet { if isOpen { refresh() } } }
    let trust: TrustDeviceUseCase

    private let history: any ConnectionHistoryStore
    private let haptics: any HapticsGate

    init(service: any NearbySessionService, history: any ConnectionHistoryStore, haptics: any HapticsGate) {
        self.history = history
        self.haptics = haptics
        trust = TrustDeviceUseCase(service: service, history: history)
        refresh()
    }

    func refresh() {
        records = history.allRecords()
            // A device whose key is gone has to be accepted again, like a new one.
            .filter { $0.keyFingerprint != nil }
            .sorted { $0.lastConnected > $1.lastConnected }
        trusted = !TransferFeatureFlags.trustedDevices ? [] : Set(records.map(\.deviceID).filter { history.isTrusted($0) })
    }

    func isTrusted(_ peer: Peer) -> Bool { peer.deviceID.map(trusted.contains) ?? false }

    func startTrusting(_ peer: Peer) {
        haptics.light()
        trust.start(with: peer)
    }

    /// The device stays known, and may be trusted again later.
    func stopTrusting(_ deviceID: UUID) {
        haptics.light()
        guard let known = history.allRecords().first(where: { $0.deviceID == deviceID }) else { return }
        history.record(known.untrusted)
        refresh()
    }

    func forget(_ deviceID: UUID) {
        haptics.light()
        history.remove(deviceID)
        refresh()
    }
}
