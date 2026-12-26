import Domain
import Foundation

/// Lets sends to the same device take turns. The system works through uploads
/// in the order it got them, so a note would wait for all photos of the send
/// before it. This hands it only a few at a time, some of each send.
@MainActor
final class UploadTurns: FileUploadGate {
    /// To one device. Fewer leave pauses between small files, more slow each
    /// other down (measured with `TransferBenchmark`).
    static let atOnce = 6
    /// Each send gets these, however many others there are.
    static let atLeast = 2

    weak var events: (any FileUploadEvents)?
    private let gate: any FileUploadGate
    private var waiting: [FileUploadRequest] = []
    private var running: [String: FileUploadRequest] = [:]
    /// In the background the system has to have everything, since the app may
    /// not get to give it more.
    var handsOverAll = false { didSet { startNext() } }

    init(_ gate: any FileUploadGate) {
        self.gate = gate
        gate.events = self
    }

    @discardableResult
    func upload(_ request: FileUploadRequest) -> Progress {
        waiting.append(request)
        startNext()
        return Progress(totalUnitCount: max(1, request.expectedBytes))
    }

    func cancelUploads(withPrefix prefix: String) {
        waiting.removeAll { $0.itemKey.hasPrefix(prefix) }
        for key in running.keys where key.hasPrefix(prefix) { running[key] = nil }
        gate.cancelUploads(withPrefix: prefix)
        startNext()
    }

    func missingBytes(of request: FileUploadRequest) async -> MissingBytesAnswer { await gate.missingBytes(of: request) }

    private static func send(_ request: FileUploadRequest) -> Substring { request.itemKey.prefix { $0 != "/" } }

    private func startNext() {
        guard !waiting.isEmpty else { return }
        var sends: [String: Set<Substring>] = [:] // by device
        var runningOf: [Substring: Int] = [:]
        for request in running.values {
            sends[request.serverKey, default: []].insert(Self.send(request))
            runningOf[Self.send(request), default: 0] += 1
        }
        for request in waiting { sends[request.serverKey, default: []].insert(Self.send(request)) }

        var stillWaiting: [FileUploadRequest] = [], starting: [FileUploadRequest] = []
        for request in waiting {
            let send = Self.send(request)
            let share = max(Self.atLeast, Self.atOnce / max(1, sends[request.serverKey]?.count ?? 1))
            if handsOverAll || runningOf[send, default: 0] < share {
                runningOf[send, default: 0] += 1
                running[request.itemKey] = request
                starting.append(request)
            } else {
                stillWaiting.append(request)
            }
        }
        waiting = stillWaiting
        // After the bookkeeping: one that fails at once may start others.
        for request in starting { gate.upload(request) }
    }
}

extension UploadTurns: FileUploadEvents {
    func uploadProgressed(itemKey: String, sentBytes: Int64, totalBytes: Int64) {
        events?.uploadProgressed(itemKey: itemKey, sentBytes: sentBytes, totalBytes: totalBytes)
    }

    func uploadFinished(itemKey: String, outcome: FileUploadOutcome) {
        running[itemKey] = nil
        events?.uploadFinished(itemKey: itemKey, outcome: outcome)
        startNext()
    }

    func wokenForUploads() { events?.wokenForUploads() }
}
