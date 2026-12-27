import Domain
import Foundation

/// Uploads over the connection to a device, for when its server can't be
/// reached. The device takes them the same way.
@MainActor
final class ConnectionUploads: FileUploadGate {
    weak var events: (any FileUploadEvents)?
    /// To the device that proved this key.
    private let connection: (_ key: String) -> PeerChannel.Connection?
    private let onChange: (_ isRunning: Bool) -> Void
    /// How long a question may take. As long as one to the server.
    private let questionTime: Duration
    private let turns: AsyncTurns
    private var running: [String: (key: String, task: Task<Void, Never>)] = [:] { didSet { onChange(!running.isEmpty) } }

    init(
        atOnce: Int, questionTime: Duration = .seconds(10), connection: @escaping (_ key: String) -> PeerChannel.Connection?,
        onChange: @escaping (_ isRunning: Bool) -> Void
    ) {
        turns = AsyncTurns(atOnce)
        self.questionTime = questionTime
        self.connection = connection
        self.onChange = onChange
    }

    @discardableResult
    func upload(_ request: FileUploadRequest) -> Progress {
        running[request.itemKey]?.task.cancel()
        running[request.itemKey] = (request.serverKey, Task { [weak self, turns] in
            var outcome = FileUploadOutcome.transport("not connected")
            do {
                try await turns.take()
                defer { turns.give() }
                if let connection = self?.connection(request.serverKey) {
                    let answer = try await PeerChannel.upload(request, over: connection) { sent in
                        guard !Task.isCancelled else { return }
                        self?.events?.uploadProgressed(
                            itemKey: request.itemKey, sentBytes: sent, totalBytes: request.expectedBytes)
                    }
                    outcome = FileUploadOutcome(status: answer.status)
                }
            } catch {
                outcome = .transport(String(describing: error))
            }
            // Whoever cancelled it knows, and may have started it again.
            guard !Task.isCancelled, let self else { return }
            running[request.itemKey] = nil
            events?.uploadFinished(itemKey: request.itemKey, outcome: outcome)
        })
        return Progress(totalUnitCount: max(1, request.expectedBytes))
    }

    func cancelUploads(withPrefix prefix: String) {
        for (itemKey, upload) in running where itemKey.hasPrefix(prefix) {
            upload.task.cancel()
            running[itemKey] = nil
        }
    }

    /// The connection to the device that proved `key` is over. Its uploads
    /// might not notice for a minute.
    func end(to key: String) {
        let ended = running.filter { $0.value.key == key }
        for (itemKey, upload) in ended {
            upload.task.cancel()
            running[itemKey] = nil
        }
        for itemKey in ended.keys { events?.uploadFinished(itemKey: itemKey, outcome: .transport("the connection ended")) }
    }

    func missingBytes(of request: FileUploadRequest) async -> MissingBytesAnswer {
        guard let connection = connection(request.serverKey) else { return .failed(.transport("not connected")) }
        // Whichever comes first. Nothing else notices a question that got lost,
        // and the transfer would stand still for as long as the connection.
        let (answers, continuation) = AsyncStream.makeStream(of: MissingBytesAnswer.self)
        let question = Task {
            do {
                let answer = try await PeerChannel.askForMissing(request, over: connection)
                continuation.yield(MissingBytesAnswer(
                    status: answer.status, missing: answer.headers[TransferHTTPHeaders.missing.lowercased()], size: request.expectedBytes))
            } catch {
                continuation.yield(.failed(.transport(String(describing: error))))
            }
        }
        let limit = Task { [questionTime] in
            // In steps: while this app is held up, the answer waits unread.
            for _ in 0..<50 {
                try? await Task.sleep(for: questionTime / 50)
                if Task.isCancelled { return }
            }
            continuation.yield(.failed(.transport("no answer")))
        }
        defer {
            question.cancel()
            limit.cancel()
        }
        for await answer in answers { return answer }
        return .failed(.cancelled)
    }
}

/// Sends each upload the way it asks for: to the server, or over the connection.
@MainActor
final class RoutedUploads: FileUploadGate {
    private enum Way { case toServer, overConnection }

    /// Reports what comes from one way.
    private final class Listener: FileUploadEvents {
        let way: Way
        weak var router: RoutedUploads?
        init(_ way: Way) { self.way = way }

        func uploadProgressed(itemKey: String, sentBytes: Int64, totalBytes: Int64) {
            guard router?.ways[itemKey] == way else { return }
            router?.events?.uploadProgressed(itemKey: itemKey, sentBytes: sentBytes, totalBytes: totalBytes)
        }

        func uploadFinished(itemKey: String, outcome: FileUploadOutcome) {
            guard let router else { return }
            // An upload that was stopped to go the other way can still say that
            // it ended, which isn't true for the one that took its place. That
            // the file arrived always counts, also from an earlier launch.
            if let way = router.ways[itemKey], way != self.way, outcome != .delivered { return }
            router.ways[itemKey] = nil
            router.events?.uploadFinished(itemKey: itemKey, outcome: outcome)
        }

        func wokenForUploads() { router?.events?.wokenForUploads() }
    }

    private let toServer: any FileUploadGate, overConnection: any FileUploadGate
    private let listeners = [Listener(.toServer), Listener(.overConnection)]
    /// Of the uploads that are running.
    private var ways: [String: Way] = [:]
    weak var events: (any FileUploadEvents)?

    init(toServer: any FileUploadGate, overConnection: any FileUploadGate) {
        (self.toServer, self.overConnection) = (toServer, overConnection)
        for listener in listeners { listener.router = self }
        toServer.events = listeners[0]
        overConnection.events = listeners[1]
    }

    @discardableResult
    func upload(_ request: FileUploadRequest) -> Progress {
        ways[request.itemKey] = request.endpoint == nil ? .overConnection : .toServer
        return gate(for: request).upload(request)
    }

    private func gate(for request: FileUploadRequest) -> any FileUploadGate { request.endpoint == nil ? overConnection : toServer }
    func missingBytes(of request: FileUploadRequest) async -> MissingBytesAnswer { await gate(for: request).missingBytes(of: request) }

    func cancelUploads(withPrefix prefix: String) {
        for key in ways.keys where key.hasPrefix(prefix) { ways[key] = nil }
        toServer.cancelUploads(withPrefix: prefix)
        overConnection.cancelUploads(withPrefix: prefix)
    }
}
