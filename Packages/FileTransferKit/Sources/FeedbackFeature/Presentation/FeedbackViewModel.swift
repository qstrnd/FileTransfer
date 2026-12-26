import Foundation
import Observation

/// The "Send Feedback" form: what's written, and how sending it goes.
@Observable
public final class FeedbackViewModel: Identifiable {
    public enum State { case writing, sending, failed, sent }

    public var message = ""
    public private(set) var state = State.writing
    public var canSend: Bool { !trimmed.isEmpty && state != .sending }
    /// Closing the form would lose what's written.
    var hasUnsentText: Bool { !trimmed.isEmpty && state != .sent }

    private var trimmed: String { message.trimmingCharacters(in: .whitespacesAndNewlines) }
    private let gate: any FeedbackGate
    private let appVersion: String
    private let system: String

    public init(gate: any FeedbackGate, appVersion: String, system: String) {
        self.gate = gate
        self.appVersion = appVersion
        self.system = system
    }

    public func send() async {
        guard canSend else { return }
        state = .sending
        do {
            try await gate.send(Feedback(message: trimmed, appVersion: appVersion, system: system))
            state = .sent
        } catch {
            state = .failed
        }
    }
}
