@testable import Domain
import Foundation

/// Stops everything that arrives at a device once it has a number of bytes, until
/// the test has done what it wants to do at that point. The main actor, where
/// tests act, can be so late on a busy machine that a file of any size would be
/// there by then.
nonisolated final class ReceptionHold: @unchecked Sendable {
    /// What becomes of the connections that were held.
    enum End {
        /// They go on, or fail by what the test did to them.
        case goOn
        /// They break off, as they do when the sender's app ends. For when the
        /// test can't tell how soon the sender stops: `URLSession` cancels an
        /// upload some time after it's asked to.
        case breakOff
    }

    private let lock = NSLock()
    // Guarded by `lock`.
    private var arrived: Int64 = 0
    private var limit: Int64?
    private var onReached: (@Sendable () -> Void)?
    private var waiting: [@Sendable () -> Void] = []
    /// Connections of an earlier one are broken.
    private var generation = 0

    /// Nothing more is read once `bytes` more have arrived, over all connections
    /// together (a little more, as they come in chunks).
    func stop(after bytes: Int64, onReached: (@Sendable () -> Void)? = nil) {
        lock.withLock {
            limit = arrived + bytes
            self.onReached = onReached
        }
    }

    /// Stops there, does `action`, and lets go.
    func interrupt(after bytes: Int64, then end: End = .goOn, _ action: @escaping @MainActor () -> Void) {
        stop(after: bytes) { [self] in
            Task { @MainActor in
                action()
                letGo(end)
            }
        }
    }

    func letGo(_ end: End = .goOn) {
        let held = lock.withLock {
            defer { waiting = [] }
            limit = nil
            if end == .breakOff { generation += 1 }
            return waiting
        }
        for receive in held { receive() }
    }

    func connection(_ real: any UploadConnection) -> any UploadConnection {
        Connection(real, self, generation: lock.withLock { generation })
    }

    private func isBroken(_ connection: Connection) -> Bool { lock.withLock { connection.generation != generation } }

    /// Now, or once the test lets go.
    private func whenOpen(_ receive: @escaping @Sendable () -> Void) {
        let (isHeld, onReached) = lock.withLock {
            guard let limit, arrived >= limit else { return (false, nil as (@Sendable () -> Void)?) }
            defer { self.onReached = nil }
            waiting.append(receive)
            return (true, self.onReached)
        }
        if isHeld { onReached?() } else { receive() }
    }

    private func add(_ count: Int) { lock.withLock { arrived += Int64(count) } }

    private final class Connection: UploadConnection, @unchecked Sendable {
        private let real: any UploadConnection
        private let hold: ReceptionHold
        let generation: Int
        /// Set before anything is received.
        private var queue = DispatchQueue.main

        init(_ real: any UploadConnection, _ hold: ReceptionHold, generation: Int) {
            (self.real, self.hold, self.generation) = (real, hold, generation)
        }

        func receive(atMost count: Int, _ handler: @escaping @Sendable (Data?, Bool, String?) -> Void) {
            hold.whenOpen { [self] in
                guard !hold.isBroken(self) else { return queue.async { handler(nil, true, nil) } }
                real.receive(atMost: count) { [self] data, isComplete, error in
                    guard !hold.isBroken(self) else { return handler(nil, true, nil) }
                    hold.add(data?.count ?? 0)
                    handler(data, isComplete, error)
                }
            }
        }

        var losesAnswers: Bool { real.losesAnswers }
        func start(on queue: DispatchQueue) {
            self.queue = queue
            real.start(on: queue)
        }
        func onEnd(_ handler: @escaping @Sendable (String?) -> Void) { real.onEnd(handler) }
        func send(_ data: Data, isLast: Bool, _ done: @escaping @Sendable () -> Void) { real.send(data, isLast: isLast, done) }
        func cancel() { real.cancel() }
    }
}
