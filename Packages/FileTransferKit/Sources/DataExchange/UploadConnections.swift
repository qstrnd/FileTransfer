import Domain
import Foundation
import Network

/// A connection to the server.
nonisolated final class ServerUploadConnection: UploadConnection {
    private let connection: NWConnection
    let isEncrypted: Bool
    init(_ connection: NWConnection, isEncrypted: Bool = true) {
        self.connection = connection
        self.isEncrypted = isEncrypted
    }

    let losesAnswers = true
    func start(on queue: DispatchQueue) { connection.start(queue: queue) }

    func onEnd(_ handler: @escaping @Sendable (String?) -> Void) {
        connection.stateUpdateHandler = { state in
            switch state {
            case .failed(let error): handler("\(error)")
            case .cancelled: handler(nil)
            default: break
            }
        }
    }

    func receive(atMost count: Int, _ handler: @escaping @Sendable (Data?, Bool, String?) -> Void) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: count) { data, _, isComplete, error in
            handler(data, isComplete, error.map { "\($0)" })
        }
    }

    func send(_ data: Data, isLast: Bool, _ done: @escaping @Sendable () -> Void) {
        connection.send(
            content: data, contentContext: isLast ? .finalMessage : .defaultMessage, isComplete: true,
            completion: .contentProcessed { _ in done() })
    }

    func cancel() { connection.cancel() }
}

/// A stream of the connection between the two devices.
nonisolated final class StreamUploadConnection: UploadConnection, @unchecked Sendable {
    private let lock = NSLock()
    // Guarded by `lock`.
    /// Let go of once over, however long this object stays around.
    private var stream: (stream: PeerChannel.Stream, connection: PeerChannel.Connection)?
    private var queue = DispatchQueue.main
    private var ended: (@Sendable (String?) -> Void)?
    private var tasks: [Int: Task<Void, Never>] = [:]
    private var started = 0
    private var isOver = false
    private var waiter: CheckedContinuation<Void, Never>?

    init(_ stream: PeerChannel.Stream, over connection: PeerChannel.Connection) { self.stream = (stream, connection) }

    let losesAnswers = false
    func start(on queue: DispatchQueue) { lock.withLock { self.queue = queue } }
    func onEnd(_ handler: @escaping @Sendable (String?) -> Void) { lock.withLock { ended = handler } }

    func receive(atMost count: Int, _ handler: @escaping @Sendable (Data?, Bool, String?) -> Void) {
        run { stream, connection in
            do {
                let data = try await PeerChannel.read(count, on: stream, over: connection)
                return { handler(data, data.isEmpty, nil) }
            } catch {
                return { handler(nil, false, "\(error)") }
            }
        }
    }

    func send(_ data: Data, isLast: Bool, _ done: @escaping @Sendable () -> Void) {
        run { stream, connection in
            try? await PeerChannel.write(data, on: stream, over: connection)
            return done
        }
    }

    private func run(_ work: @escaping @Sendable (PeerChannel.Stream, PeerChannel.Connection) async -> @Sendable () -> Void) {
        lock.withLock {
            guard !isOver, let (stream, connection) = stream else { return }
            let queue = queue, id = started
            started += 1
            tasks[id] = Task { [weak self] in
                let report = await work(stream, connection)
                self?.isDone(id)
                queue.async(execute: report)
            }
        }
    }

    private func isDone(_ id: Int) { lock.withLock { tasks[id] = nil } }

    func cancel() {
        let (ended, waiter) = lock.withLock {
            defer { isOver = true; self.waiter = nil }
            tasks.values.forEach { $0.cancel() }
            tasks = [:]
            stream = nil
            return (isOver ? nil : self.ended.map { handler in (handler, queue) }, self.waiter)
        }
        if let (handler, queue) = ended { queue.async { handler(nil) } }
        waiter?.resume()
    }

    /// The stream stays open only as long as someone holds on to it.
    func waitUntilOver() async {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let isOver = lock.withLock {
                    if !self.isOver { waiter = continuation }
                    return self.isOver
                }
                if isOver { continuation.resume() }
            }
        } onCancel: {
            cancel()
        }
    }
}
