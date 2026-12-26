import Domain
import Foundation
import Network

/// One connection to one device, from the first request to the end.
@MainActor
final class PeerLink {
    enum Phase {
        /// We asked; waiting for their answer.
        case dialing
        /// They asked; waiting for this device's answer.
        case asking
        case connected
        case closed
    }

    final class OutgoingFile {
        let progress: Progress
        var delivery = DeliveryProgress()
        init(_ progress: Progress) { self.progress = progress }
    }

    /// Who is on the other end. For a link we opened, what we expect until
    /// they answer; after that, what they proved.
    var peer: Peer
    private(set) var phase: Phase
    /// What we connected to, for a link we opened.
    var announcement: DeviceAnnouncement?
    var isReconnect = false
    /// Set once they said who they are.
    var introduction: PeerIntroduction?
    private(set) var connection: PeerChannel.Connection?
    /// Batches already announced to the delegate.
    var announcedTransfers: Set<String> = []
    /// Files on their way to the other device, by item key.
    var outgoing: [String: OutgoingFile] = [:]

    /// How far working out a code with the other device has got.
    enum Comparison {
        case asked(nonce: Data)
        case answered(nonce: Data, commitment: Data)
    }
    var comparison: Comparison?

    /// Messages leave in the order they were posted.
    private let outbox = AsyncStream.makeStream(of: PeerMessage.self)
    private var isWriting = false
    private var tasks: [Task<Void, Never>] = []
    private var answerWaiters: [CheckedContinuation<Bool, Never>] = []
    private(set) var isShut = false
    private var shutWaiters: [CheckedContinuation<Void, Never>] = []

    init(peer: Peer, phase: Phase, connection: PeerChannel.Connection? = nil) {
        self.peer = peer
        self.phase = phase
        self.connection = connection
    }

    /// Ties `task` to the link: it's cancelled when the link shuts.
    func run(_ task: Task<Void, Never>) {
        if isShut { task.cancel() } else { tasks.append(task) }
    }

    func attach(_ connection: PeerChannel.Connection) { self.connection = connection }

    func startWriting(on control: PeerChannel.Stream) {
        isWriting = true
        let messages = outbox.stream
        run(Task {
            for await message in messages {
                do { try await PeerChannel.send(message, on: control) } catch { return }
            }
        })
    }

    func post(_ message: PeerMessage) { outbox.continuation.yield(message) }

    func markConnected() {
        phase = .connected
        answer(true)
    }

    /// Whether the link gets connected; waits while that's undecided. A file
    /// can overtake the message that accepts the connection.
    func isAccepted() async -> Bool {
        switch phase {
        case .connected: true
        case .closed: false
        case .dialing, .asking: await withCheckedContinuation { answerWaiters.append($0) }
        }
    }

    /// Says `last` and shuts once the other side has hung up, or after a second.
    func close(saying last: PeerMessage) {
        guard phase != .closed else { return }
        guard isWriting else { return shut() }
        phase = .closed
        answer(false)
        post(last)
        outbox.continuation.finish()
        Task {
            try? await Task.sleep(for: .seconds(1))
            shut()
        }
    }

    func waitUntilShut() async {
        if !isShut { await withCheckedContinuation { shutWaiters.append($0) } }
    }

    /// Ends the link now.
    func shut() {
        isShut = true
        phase = .closed
        answer(false)
        outbox.continuation.finish()
        tasks.forEach { $0.cancel() }
        tasks = []
        // Letting go of it is what closes it.
        connection = nil
        shutWaiters.forEach { $0.resume() }
        shutWaiters = []
    }

    private func answer(_ accepted: Bool) {
        answerWaiters.forEach { $0.resume(returning: accepted) }
        answerWaiters = []
    }
}
