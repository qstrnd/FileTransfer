import Foundation
import Testing
@testable import FileTransfer

struct SystemProgressTests {

    /// Everything the system could have seen, not just the last value.
    private final class Watcher: NSObject {
        private(set) var sawFinished = false
        private var observations: [NSKeyValueObservation] = []
        init(_ progress: Progress) {
            super.init()
            observations = [
                progress.observe(\.totalUnitCount) { [weak self] progress, _ in self?.look(progress) },
                progress.observe(\.completedUnitCount) { [weak self] progress, _ in self?.look(progress) },
            ]
        }
        private func look(_ progress: Progress) { if progress.fractionCompleted >= 1 { sawFinished = true } }
    }

    @Test func isNeverFinishedWhileTransfersComeAndGo() {
        let progress = Progress()
        let watcher = Watcher(progress)
        let shown = SystemProgress(progress)
        let gigabyte: Int64 = 1_000_000_000
        shown.show(done: 3 * gigabyte, of: 6 * gigabyte)
        #expect(progress.fractionCompleted == 0.5)
        // Paused: nothing is on the way, and what's shown stays.
        shown.show(done: 0, of: 0)
        #expect(progress.fractionCompleted == 0.5)
        // A large one ended, and a small one is left.
        shown.show(done: 10, of: 1000)
        // All sent, but not confirmed yet.
        shown.show(done: 6 * gigabyte, of: 6 * gigabyte)
        #expect(!watcher.sawFinished)
        shown.finish()
        #expect(watcher.sawFinished && progress.isFinished)
    }
}
