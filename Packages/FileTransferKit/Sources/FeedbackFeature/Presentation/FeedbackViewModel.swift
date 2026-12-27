import Foundation
import Observation

/// The "Send Feedback" form: what's written, and how sending it goes. The
/// draft is kept until it was sent, also when the form is closed.
@Observable
public final class FeedbackViewModel: Identifiable {
    public enum State { case writing, sending, failed, full, sent }

    public var message: String {
        didSet { if message != oldValue { save() } }
    }
    public private(set) var screenshots: [Data]
    public private(set) var state = State.writing
    /// Chosen pictures that are still being made smaller.
    public private(set) var isAddingScreenshots = false

    public var remainingScreenshots: Int { FeedbackDraft.screenshotLimit - screenshots.count }
    var isEmpty: Bool { trimmed.isEmpty && screenshots.isEmpty }

    private var sendsAgainAt: Date?
    private var draft: FeedbackDraft {
        FeedbackDraft(message: message, screenshots: screenshots, sendsAgainAt: sendsAgainAt)
    }
    private var trimmed: String { message.trimmingCharacters(in: .whitespacesAndNewlines) }
    private let gate: any FeedbackGate
    private let store: any FeedbackDraftStore
    private let screenshotGate: any ScreenshotGate
    private let now: () -> Date
    private let appVersion: String
    private let system: String

    public init(
        gate: any FeedbackGate,
        store: any FeedbackDraftStore,
        screenshotGate: any ScreenshotGate,
        appVersion: String,
        system: String,
        now: @escaping () -> Date = Date.init
    ) {
        self.gate = gate
        self.store = store
        self.screenshotGate = screenshotGate
        self.now = now
        self.appVersion = appVersion
        self.system = system
        let draft = store.load()
        message = draft.message
        screenshots = draft.screenshots
        sendsAgainAt = draft.sendsAgainAt
    }

    /// How long until sending works again. Nil when it does.
    public func wait() -> TimeInterval? { draft.wait(at: now()) }

    public func canSend() -> Bool {
        !trimmed.isEmpty && state != .sending && !isAddingScreenshots && wait() == nil
    }

    public func add(_ pictures: [Data]) async {
        isAddingScreenshots = true
        for picture in pictures.prefix(remainingScreenshots) {
            if let small = await screenshotGate.prepared(picture), remainingScreenshots > 0 { screenshots.append(small) }
        }
        isAddingScreenshots = false
        save()
    }

    public func removeScreenshot(at index: Int) {
        guard state != .sending, screenshots.indices.contains(index) else { return }
        screenshots.remove(at: index)
        save()
    }

    public func clear() {
        guard state != .sending else { return }
        screenshots = []
        message = ""
        state = .writing
        save()
    }

    public func send() async {
        guard canSend() else { return }
        state = .sending
        do {
            let wait = try await gate.send(Feedback(message: trimmed, screenshots: screenshots, appVersion: appVersion, system: system))
            sendsAgainAt = now().addingTimeInterval(wait)
            screenshots = []
            message = ""
            state = .sent
        } catch {
            switch error {
            case .notDelivered: state = .failed
            case .full: state = .full
            case .tooSoon(let wait):
                sendsAgainAt = now().addingTimeInterval(wait)
                state = .writing
            }
        }
        save()
    }

    private func save() { store.save(draft) }
}
