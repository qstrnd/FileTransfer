import CoreSystemInterfaces
import Domain
import Foundation
import Observation
import OSLog

/// Every send of photos or files that is under way, or that failed and waits
/// for the user, oldest first. They run side by side and don't know of each
/// other; each is an `OutgoingBatchSender`.
@Observable
@MainActor
final class OutgoingSends {
    private(set) var all: [OutgoingBatchSender] = []
    /// See `OutgoingBatchSender.onEnd`.
    @ObservationIgnored var onEnd: (SendOutcome, _ bytes: Double) -> Void = { _, _ in }

    private let history: any TransferHistoryGate
    private let attachmentCache: any AttachmentCacheGate
    private let haptics: any HapticsGate

    init(history: any TransferHistoryGate, attachmentCache: any AttachmentCacheGate, haptics: any HapticsGate) {
        self.history = history
        self.attachmentCache = attachmentCache
        self.haptics = haptics
    }

    subscript(id: UUID) -> OutgoingBatchSender? { all.first { $0.id == id } }

    /// Paused ones wait for a device to come back, so nothing of them moves.
    func isAnyMoving(to peer: Peer) -> Bool {
        all.contains { sender in
            sender.recipients.contains(peer) && sender.transfer.map { !$0.isComplete && !$0.isPaused } ?? false
        }
    }

    var isAnyUnfinished: Bool { all.contains { $0.transfer?.isComplete == false } }

    /// - Parameter title: What is sent, as the history names it.
    /// - Parameter log: The caller's, so its log tells photos and files apart.
    func start(
        _ title: String,
        to peers: [Peer],
        itemsPerPeer: Int,
        recordID: UUID,
        log: Logger,
        makeRecord: @escaping @MainActor () async -> TransferRecord,
        send: @escaping OutgoingBatchSender.Send
    ) {
        guard itemsPerPeer > 0, !peers.isEmpty else { return }
        add(title: title, log: log).start(
            to: peers, itemsPerPeer: itemsPerPeer, recordID: recordID, makeRecord: makeRecord, send: send)
    }

    /// See `OutgoingBatchSender.resume`.
    func resume(to peer: Peer, log: Logger, send: OutgoingBatchSender.Send) {
        let sender = add(title: nil, log: log)
        sender.resume(to: peer, send: send)
        // There was nothing left to send.
        if sender.transfer == nil { remove(sender) }
    }

    private func add(title: String?, log: Logger) -> OutgoingBatchSender {
        let sender = OutgoingBatchSender(
            title: title, history: history, attachmentCache: attachmentCache, haptics: haptics, log: log)
        sender.onEnd = { [weak self] in self?.onEnd($0, $1) }
        sender.onClose = { [weak self, weak sender] in
            if let sender { self?.remove(sender) }
        }
        all.append(sender)
        return sender
    }

    private func remove(_ sender: OutgoingBatchSender) { all.removeAll { $0 === sender } }
}
