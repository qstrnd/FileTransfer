#if DEBUG
import DataExchange
import Domain
import Foundation

/// Stands in for the network in scenario mode: the scenario's
/// devices are always nearby, accept every connection, answer pings, and play
/// the events `ScenarioWorld` asks for. Nothing touches the network.
final class ScenarioNearbyService: NearbySessionService {
    weak var delegate: (any NearbySessionServiceDelegate)?

    private let scenario: AppScenario
    private(set) var isStarted = false
    /// Devices that leave a connection request waiting.
    var unanswered: Set<Peer.ID> = []
    /// Found again on every rescan, so nothing else stays on screen for long.
    var nearby: [Peer]
    private var startWaiters: [CheckedContinuation<Void, Never>] = []

    init(scenario: AppScenario) {
        self.scenario = scenario
        nearby = scenario.peers
    }

    /// Returns once the screen has started the session (on its first appearance).
    func waitUntilStarted() async {
        if isStarted { return }
        await withCheckedContinuation { startWaiters.append($0) }
    }

    // MARK: - NearbySessionService

    func start(displayName: String) {
        nearby.forEach { delegate?.didDiscover(peer: $0) }
        guard !isStarted else { return }
        isStarted = true
        startWaiters.forEach { $0.resume() }
        startWaiters = []
    }

    func stop() {}

    /// The presence sweep rescans every 20 s; every scripted device is still here.
    func refreshDiscovery() {
        nearby.forEach { delegate?.didDiscover(peer: $0) }
    }

    func connect(to peer: Peer, isReconnect: Bool) {
        guard !unanswered.contains(peer.id) else { return }
        // The scripted device, with the key it proves.
        let connected = scenario.peers.first { $0 == peer } ?? peer
        Task { self.delegate?.didConnect(peer: connected) }
    }

    func disconnect(from peer: Peer) {
        Task { self.delegate?.didDisconnect(peer: peer) }
    }

    func acceptInvitation(from peer: Peer) {
        Task { self.delegate?.didConnect(peer: peer) }
    }

    func declineInvitation(from peer: Peer) {}
    func forget(_ peer: Peer) {}

    func send(text: String, to peer: Peer) {}

    /// Keepalive: the scripted devices always answer.
    func sendPing(to peer: Peer) {
        Task { self.delegate?.didReceivePong(from: peer) }
    }

    /// Reports each file part way and never finishes, so the send stays on
    /// screen with a fixed progress.
    func sendMedia(
        _ files: [MediaFileToSend], to peer: Peer,
        onItemCompleted: @escaping @MainActor (Result<Void, TransferSendError>) -> Void
    ) -> [Progress] {
        files.map { _ in stalledProgress() }
    }

    func sendFiles(
        _ files: [FileToSend], to peer: Peer,
        onItemCompleted: @escaping @MainActor (Result<Void, TransferSendError>) -> Void
    ) -> [Progress] {
        // The last of several sends failed.
        if scenario.id == .sendingSeveral, peer == scenario.peers[1] {
            files.forEach { _ in onItemCompleted(.failure(.peerUnreachable)) }
        }
        return files.map { _ in stalledProgress() }
    }

    private func stalledProgress() -> Progress {
        let progress = Progress(totalUnitCount: 1_000)
        progress.completedUnitCount = Int64(scenario.sendFraction * 1_000)
        if scenario.id == .sendingPaused { progress.pause() }
        return progress
    }

    // MARK: - Scripted incoming events

    func deliverMessage(_ text: String, from peer: Peer) {
        delegate?.didReceive(message: TransferMessage(senderName: peer.displayName, text: text))
    }

    func deliverPhotos(_ urls: [URL], from peer: Peer) {
        let transferID = "scenario-\(UUID().uuidString)"
        delegate?.didStartReceivingMedia(transferID: transferID, totalCount: urls.count, from: peer)
        for (index, url) in urls.enumerated() {
            delegate?.didReceiveMediaItem(
                transferID: transferID, index: index, totalCount: urls.count,
                at: url, kind: .regular, fileName: url.deletingPathExtension().lastPathComponent,
                from: peer
            )
        }
    }

    func deliverFolder(_ url: URL, from peer: Peer) {
        let transferID = "scenario-\(UUID().uuidString)"
        delegate?.didStartReceivingFile(transferID: transferID, totalCount: 1, from: peer)
        delegate?.didReceiveFile(transferID: transferID, index: 0, totalCount: 1, at: url, name: url.lastPathComponent, from: peer)
    }

    func deliverInvitation(from peer: Peer) {
        delegate?.didReceiveInvitation(from: peer)
    }
}
#endif
