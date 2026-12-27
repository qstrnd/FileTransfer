import CoreSystemInterfaces
import Domain
import Foundation
import Observation
import OSLog

/// The workflow shared by sending photos and sending files: send one batch to
/// several devices, follow it until every item has an outcome, and let the
/// user cancel it or retry the devices it failed for.
///
/// - Success: it shows "Sent!" briefly and closes on its own.
/// - Failure: it stays until the user taps Retry or Close. Retry sends
///   the whole batch again to the devices that didn't get all of it, since
///   receivers drop a batch that arrives incomplete.
/// - Cancel: stops every item still in flight. The history record goes too,
///   unless some device had already received the whole batch.
@Observable
@MainActor
final class OutgoingBatchSender: Identifiable {
    typealias ItemCompletion = @MainActor (Result<Void, TransferSendError>) -> Void
    /// Sends the batch to one device and returns the progress of each item it
    /// started. An empty array means nothing could be sent to that device.
    typealias Send = @MainActor (Peer, @escaping ItemCompletion) -> [Progress]

    let id = UUID()
    /// What is sent, as the history names it.
    let title: String?
    /// The devices of the current attempt.
    private(set) var recipients: [Peer] = []
    /// The attempt on screen; nil when there's nothing to show.
    private(set) var transfer: OutgoingBatchTransfer?
    /// Devices a Retry would send to: the batch failed for them and they
    /// haven't received it in an earlier attempt.
    private(set) var retryablePeerIDs: Set<Peer.ID> = []
    /// Called when an attempt ends, with the size of the batch for all devices
    /// together. Sent means that every device got everything.
    @ObservationIgnored var onEnd: (SendOutcome, _ bytes: Double) -> Void = { _, _ in }
    /// Called when there's nothing more to show: sent, cancelled or closed.
    @ObservationIgnored var onClose: () -> Void = {}

    private let history: any TransferHistoryGate
    private let attachmentCache: any AttachmentCacheGate
    private let haptics: any HapticsGate
    private let log: Logger

    private var ledger = OutgoingBatchLedger(itemsPerPeer: 0)
    private var send: Send?
    private var progresses: [Progress] = []
    private var pollingTask: Task<Void, Never>?
    private var dismissTask: Task<Void, Never>?

    private var recordID: UUID?
    private var recordTask: Task<Void, Never>?
    private var recordAdded = false
    private var recordDiscarded = false

    init(
        title: String? = nil,
        history: any TransferHistoryGate,
        attachmentCache: any AttachmentCacheGate,
        haptics: any HapticsGate,
        log: Logger
    ) {
        self.title = title
        self.history = history
        self.attachmentCache = attachmentCache
        self.haptics = haptics
        self.log = log
    }

    // MARK: - Intents

    /// Sends a new batch of `itemsPerPeer` items to `peers`. `makeRecord`
    /// builds the history record (caching attachments under `recordID`); it
    /// runs alongside the send.
    func start(
        to peers: [Peer],
        itemsPerPeer: Int,
        recordID: UUID,
        makeRecord: @escaping @MainActor () async -> TransferRecord,
        send: @escaping Send
    ) {
        guard itemsPerPeer > 0, !peers.isEmpty else { return }
        finish(discardingUndelivered: false)

        ledger = OutgoingBatchLedger(itemsPerPeer: itemsPerPeer)
        self.send = send
        self.recordID = recordID
        recordAdded = false
        recordDiscarded = false
        // Holds on to self: copying large attachments can outlast the send.
        recordTask = Task {
            let record = await makeRecord()
            guard self.recordID == recordID else { return }
            if recordDiscarded {
                attachmentCache.delete(recordID: recordID)
            } else {
                history.add(record)
                recordAdded = true
            }
        }
        run(peers)
    }

    /// Shows and follows a batch `peer` got a part of before the app was closed.
    /// Its history record is from back then.
    func resume(to peer: Peer, send: Send) {
        finish(discardingUndelivered: false)
        recordID = nil
        let started = send(peer) { [weak self] result in
            self?.settle(result, for: peer.id, attempt: 1)
        }
        guard !started.isEmpty else { return }
        ledger = OutgoingBatchLedger(itemsPerPeer: started.count)
        _ = ledger.begin([peer.id])
        recipients = [peer]
        transfer = OutgoingBatchTransfer(totalItems: started.count, peerCount: 1)
        progresses = started
        startPolling()
    }

    /// Stops every item still in flight and closes.
    func cancel() {
        guard let transfer else { return }
        if !transfer.isComplete { onEnd(.cancelled, totalBytes) }
        log.info("cancel — stopping \(self.progresses.count) item(s)")
        let inFlight = progresses
        // Outcomes of the cancelled items must not reach the next attempt.
        ledger.endAttempt()
        for progress in inFlight { progress.cancel() }
        finish(discardingUndelivered: true)
    }

    /// Sends the batch again to the devices it failed for, among `connected`.
    func retry(connected: [Peer]) {
        let peers = connected.filter { retryablePeerIDs.contains($0.id) }
        guard !peers.isEmpty, transfer?.isComplete == true else { return }
        log.info("retry — \(peers.count) device(s)")
        run(peers)
    }

    /// Closes a failed send (its Close button).
    func dismiss() {
        finish(discardingUndelivered: false)
    }

    // MARK: - Attempts

    private func run(_ peers: [Peer]) {
        guard let send else { return }
        dismissTask?.cancel()
        let attempt = ledger.begin(peers.map(\.id))
        retryablePeerIDs = []
        recipients = peers
        transfer = OutgoingBatchTransfer(totalItems: ledger.itemsPerPeer, peerCount: peers.count)
        progresses = []
        startPolling()
        for peer in peers {
            let peerID = peer.id
            let started = send(peer) { [weak self] result in
                self?.settle(result, for: peerID, attempt: attempt)
            }
            progresses += started
            if started.isEmpty {
                log.error("nothing could be sent to \(peer.displayName, privacy: .private(mask: .hash))")
                for _ in 0..<ledger.itemsPerPeer {
                    settle(.failure(.peerUnreachable), for: peerID, attempt: attempt)
                }
            }
        }
    }

    private func settle(_ result: Result<Void, TransferSendError>, for peer: Peer.ID, attempt: Int) {
        let succeeded = if case .success = result { true } else { false }
        guard ledger.record(success: succeeded, for: peer, attempt: attempt) else { return }
        if case .failure(let error) = result {
            log.error("item failed: \(error.localizedDescription, privacy: .public)")
            transfer?.recordFailure(error)
        } else {
            transfer?.recordCompletion()
        }
        guard let transfer, transfer.isComplete else { return }

        pollingTask?.cancel()
        pollingTask = nil
        // A resumed batch isn't the whole one, so it can't be sent again.
        retryablePeerIDs = send == nil ? [] : ledger.retryablePeers
        onEnd(transfer.hasFailed ? .failed : .sent, totalBytes)
        // One outcome haptic for the whole batch (all items, all devices).
        if transfer.hasFailed {
            haptics.heavy()
        } else {
            haptics.success()
            dismissTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(1.5))
                guard !Task.isCancelled else { return }
                self?.finish(discardingUndelivered: false)
            }
        }
    }

    private func finish(discardingUndelivered: Bool) {
        pollingTask?.cancel()
        pollingTask = nil
        dismissTask?.cancel()
        dismissTask = nil
        let wasShown = transfer != nil
        transfer = nil
        progresses = []
        retryablePeerIDs = []
        send = nil
        if discardingUndelivered, ledger.delivered.isEmpty, let recordID {
            discardRecord(recordID)
        }
        if wasShown { onClose() }
    }

    /// Removes the batch's history record, now or once it has been built.
    private func discardRecord(_ id: UUID) {
        recordDiscarded = true
        if recordAdded {
            history.delete(id)
            attachmentCache.delete(recordID: id)
        }
    }

    private var totalBytes: Double { progresses.reduce(0) { $0 + Double($1.totalUnitCount) } }

    private func startPolling() {
        pollingTask?.cancel()
        pollingTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
                guard let self, transfer != nil else { break }
                let total = totalBytes
                let completed = progresses.reduce(0.0) { $0 + Double($1.completedUnitCount) }
                if total > 0 { transfer?.progress = completed / total }
                if transfer?.totalBytes != total { transfer?.totalBytes = total }
                let open = progresses.filter { !$0.isFinished && !$0.isCancelled }
                let isPaused = !open.isEmpty && open.allSatisfy(\.isPaused)
                if transfer?.isPaused != isPaused { transfer?.isPaused = isPaused }
            }
        }
    }
}
