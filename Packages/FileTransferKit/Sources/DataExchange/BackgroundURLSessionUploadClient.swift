import CoreNetworking
import CoreUtilities
import Domain
import Foundation
import OSLog

/// Uploads files to peers' transfer servers using a background
/// `URLSessionConfiguration` from day one: file-based upload tasks survive
/// app suspension (Phase 2), and while the app is active the delegate
/// callbacks fire normally, so foreground behavior matches a regular session.
///
/// Progress and completion flow through `FileUploadEvents` keyed by the
/// request's `itemKey`, which is also stored as `taskDescription` so
/// completions can be matched even after a relaunch reattaches the session.
@MainActor
public final class BackgroundURLSessionUploadClient: NSObject, FileUploadGate {
    nonisolated private static let log = Logger(subsystem: "com.qstrnd.FileTransfer", category: "UploadClient")
    public nonisolated static let sessionIdentifier = "com.qstrnd.FileTransfer.upload"

    /// One background session identifier ⇒ one client. The facade composes
    /// against this instance, and `awakeForBackgroundEvents` can reattach the
    /// session on a cold background launch without the facade existing yet.
    public static let shared = BackgroundURLSessionUploadClient()

    /// Forces session (re)creation so a cold-launched app reattaches the
    /// delegate and receives the queued task completions.
    public static func awakeForBackgroundEvents() {
        _ = shared.session
    }

    public weak var events: (any FileUploadEvents)?

    /// Tests pass a session that doesn't outlive them.
    private let configuration: URLSessionConfiguration?

    public init(configuration: URLSessionConfiguration? = nil) {
        self.configuration = configuration
    }

    private lazy var session: URLSession = {
        // With background continuation off, a plain ephemeral session keeps
        // uploads strictly foreground-scoped (they suspend with the app).
        let config = configuration ?? (TransferFeatureFlags.backgroundTransferAndLiveActivity
            ? URLSessionConfiguration.background(withIdentifier: Self.sessionIdentifier)
            : .ephemeral)
        config.isDiscretionary = false
        config.sessionSendsLaunchEvents = TransferFeatureFlags.backgroundTransferAndLiveActivity
        config.allowsCellularAccess = false
        // `UploadTurns` decides how many of them are used.
        config.httpMaximumConnectionsPerHost = 2 * UploadTurns.atOnce
        // LAN peers should fail fast so the retry policy governs recovery,
        // not the session's own connectivity waiting.
        config.waitsForConnectivity = false
        config.timeoutIntervalForRequest = 60
        // A large file on a slow Wi-Fi takes hours. An upload that stands still
        // is noticed by `HTTPTransferSendCoordinator`.
        config.timeoutIntervalForResource = PartialTransfer.keptFor
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()

    /// For questions: a background session only takes uploads and downloads.
    private lazy var questions: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.allowsCellularAccess = false
        config.timeoutIntervalForRequest = 10
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()

    /// Attempt-level Progress objects by task identifier (main-actor only).
    private var progressByTask: [Int: Progress] = [:]
    private var itemKeyByTask: [Int: String] = [:]

    // MARK: - FileUploadGate

    @discardableResult
    public func upload(_ request: FileUploadRequest) -> Progress {
        let progress = Progress(totalUnitCount: max(1, request.expectedBytes))

        guard let baseURL = request.endpoint.baseURL,
              let url = URL(string: "/v1/transfer", relativeTo: baseURL) else {
            Self.log.error("invalid endpoint for \(request.itemKey, privacy: .public)")
            notifyFinished(itemKey: request.itemKey, outcome: .transport("invalid endpoint URL"))
            return progress
        }

        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "PUT"
        for (name, value) in request.headers {
            urlRequest.setValue(value, forHTTPHeaderField: name)
        }

        let task = session.uploadTask(with: urlRequest, fromFile: request.fileURL)
        task.taskDescription = Self.describe(request)
        progressByTask[task.taskIdentifier] = progress
        itemKeyByTask[task.taskIdentifier] = request.itemKey
        Self.log.info("upload start \(request.itemKey, privacy: .public) → \(request.endpoint.host, privacy: .private):\(request.endpoint.port) (\(request.expectedBytes) bytes)")
        task.resume()
        return progress
    }

    public func missingBytes(of request: FileUploadRequest) async -> MissingBytesAnswer {
        guard let baseURL = request.endpoint.baseURL,
              let url = URL(string: "/v1/transfer/missing", relativeTo: baseURL) else {
            return .failed(.transport("invalid endpoint URL"))
        }
        var urlRequest = URLRequest(url: url)
        urlRequest.cachePolicy = .reloadIgnoringLocalCacheData
        for (name, value) in request.headers { urlRequest.setValue(value, forHTTPHeaderField: name) }
        urlRequest.setValue(String(request.expectedBytes), forHTTPHeaderField: TransferHTTPHeaders.size)
        let trust = ServerTrust(key: request.serverKey)
        do {
            let (_, response) = try await questions.data(for: urlRequest, delegate: trust)
            guard let response = response as? HTTPURLResponse else { return .failed(.transport("no response")) }
            switch response.statusCode {
            case 200:
                guard let text = response.value(forHTTPHeaderField: TransferHTTPHeaders.missing) else { return .unsupported }
                guard let ranges = ByteRangeSet(text: text, size: request.expectedBytes) else {
                    return .failed(.transport("the answer makes no sense"))
                }
                return .missing(ranges)
            case 409: return .complete
            case 404: return .unsupported
            case let status: return .failed(.rejected(status: status))
            }
        } catch {
            return .failed(.transport(error.localizedDescription))
        }
    }

    public func cancelUploads(withPrefix transferID: String) {
        // The same item may be uploaded again before the system lists the tasks,
        // so those that start from here on are left alone.
        let stopped = itemKeyByTask.filter { $0.value.hasPrefix(transferID) }.keys
        for task in stopped { itemKeyByTask[task] = nil }
        session.getAllTasks { [weak self] tasks in
            Task { @MainActor in
                for task in tasks where task.taskDescription?.hasPrefix(transferID) == true
                    && self?.itemKeyByTask[task.taskIdentifier] == nil {
                    task.cancel()
                }
            }
        }
    }

    // MARK: - Task description

    // The system keeps it with the task, so both parts are still there when the
    // app is started again in the background.
    nonisolated private static func describe(_ request: FileUploadRequest) -> String {
        "\(request.itemKey)#\(request.serverKey)"
    }

    nonisolated private static func parts(of task: URLSessionTask) -> (itemKey: String, serverKey: String)? {
        let parts = task.taskDescription?.components(separatedBy: "#") ?? []
        return parts.count == 2 ? (parts[0], parts[1]) : nil
    }

    // MARK: - Event fan-out

    private func notifyFinished(itemKey: String, outcome: FileUploadOutcome) {
        events?.uploadFinished(itemKey: itemKey, outcome: outcome)
    }
}

// MARK: - URLSessionTaskDelegate (nonisolated; hops to main)

extension BackgroundURLSessionUploadClient: URLSessionTaskDelegate {

    /// No authority vouches for a device's certificate. The server is the right
    /// one if it proves the key the peer proved on its connection.
    public nonisolated func urlSession(
        _ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge
    ) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        ServerTrust(key: Self.parts(of: task)?.serverKey).answer(to: challenge)
    }

    /// Trusts exactly the server that proves the given key.
    nonisolated private final class ServerTrust: NSObject, URLSessionTaskDelegate {
        private let key: String?
        init(key: String?) { self.key = key }

        func urlSession(
            _ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge
        ) async -> (URLSession.AuthChallengeDisposition, URLCredential?) { answer(to: challenge) }

        func answer(to challenge: URLAuthenticationChallenge) -> (URLSession.AuthChallengeDisposition, URLCredential?) {
            guard let trust = challenge.protectionSpace.serverTrust else { return (.performDefaultHandling, nil) }
            guard let key, DeviceCertificate.fingerprint(of: trust) == key else {
                BackgroundURLSessionUploadClient.log.error("upload refused — the server proved another key")
                return (.rejectProtectionSpace, nil)
            }
            return (.useCredential, URLCredential(trust: trust))
        }
    }

    public nonisolated func urlSession(
        _ session: URLSession, task: URLSessionTask,
        didSendBodyData bytesSent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64
    ) {
        let taskID = task.taskIdentifier
        Task { @MainActor [weak self] in
            guard let self else { return }
            if let progress = progressByTask[taskID] {
                if totalBytesExpectedToSend > 0 { progress.totalUnitCount = totalBytesExpectedToSend }
                progress.completedUnitCount = totalBytesSent
            }
            if let itemKey = itemKeyByTask[taskID] {
                events?.uploadProgressed(itemKey: itemKey, sentBytes: totalBytesSent, totalBytes: totalBytesExpectedToSend)
            }
        }
    }

    /// Fired after a relaunched-for-background-events session has delivered
    /// all queued callbacks; hands control back to iOS via the stored handler.
    public nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        let identifier = session.configuration.identifier
        Task { @MainActor in
            Self.log.info("background session events drained")
            self.events?.wokenForUploads()
            BackgroundSessionCompletionStore.shared.complete(session: identifier ?? Self.sessionIdentifier)
        }
    }

    public nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let taskID = task.taskIdentifier
        let itemKeyFromTask = Self.parts(of: task)?.itemKey
        let status = (task.response as? HTTPURLResponse)?.statusCode

        let outcome: FileUploadOutcome
        if let error = error as NSError? {
            outcome = error.code == NSURLErrorCancelled
                ? .cancelled
                : .transport(error.localizedDescription)
        } else if let status {
            switch status {
            case 200, 409: outcome = .delivered   // 409 = already stored (retry after lost response)
            case 202:      outcome = .awaitingChecksum
            default:       outcome = .rejected(status: status)
            }
        } else {
            outcome = .transport("no response")
        }

        Task { @MainActor [weak self] in
            guard let self else { return }
            // Mark the attempt's Progress complete on success so summed
            // byte-based UI progress can't stall at 99% on tiny files whose
            // didSendBodyData never fired.
            if outcome == .delivered, let progress = progressByTask[taskID] {
                progress.completedUnitCount = progress.totalUnitCount
            }
            progressByTask[taskID] = nil
            let current = itemKeyByTask.removeValue(forKey: taskID)
            // One that was stopped, or of an earlier launch. That it arrived
            // still counts; how else it ended says nothing about the upload
            // that took its place.
            guard current != nil || outcome == .delivered else { return }
            guard let itemKey = current ?? itemKeyFromTask else {
                Self.log.warning("completion for unknown task \(taskID) — likely relaunch reattachment")
                return
            }
            Self.log.info("upload finished \(itemKey, privacy: .public): \(String(describing: outcome), privacy: .public)")
            notifyFinished(itemKey: itemKey, outcome: outcome)
        }
    }
}
