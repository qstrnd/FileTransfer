import Foundation

/// The text and the wait in the defaults, the screenshots as files.
public final class FeedbackDraftService: FeedbackDraftStore {
    private let defaults: UserDefaults
    private let folder: URL

    public init(
        defaults: UserDefaults = .standard,
        folder: URL = .applicationSupportDirectory.appending(path: "FeedbackDraft")
    ) {
        self.defaults = defaults
        self.folder = folder
    }

    public func load() -> FeedbackDraft {
        FeedbackDraft(
            message: defaults.string(forKey: "feedbackDraft") ?? "",
            screenshots: (0..<FeedbackDraft.screenshotLimit).compactMap { try? Data(contentsOf: file($0)) },
            sendsAgainAt: defaults.object(forKey: "feedbackSendsAgainAt") as? Date
        )
    }

    public func save(_ draft: FeedbackDraft) {
        defaults.set(draft.message, forKey: "feedbackDraft")
        defaults.set(draft.sendsAgainAt, forKey: "feedbackSendsAgainAt")
        let kept = (0..<FeedbackDraft.screenshotLimit).compactMap { try? Data(contentsOf: file($0)) }
        guard kept != draft.screenshots else { return }
        try? FileManager.default.removeItem(at: folder)
        guard !draft.screenshots.isEmpty else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (index, screenshot) in draft.screenshots.enumerated() {
            try? screenshot.write(to: file(index), options: .atomic)
        }
    }

    private func file(_ index: Int) -> URL { folder.appending(path: "\(index).jpg") }
}
