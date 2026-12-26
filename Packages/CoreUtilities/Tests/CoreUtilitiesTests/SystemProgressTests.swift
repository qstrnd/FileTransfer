@testable import CoreUtilities
import Foundation
import Testing

struct SystemProgressTests {

    /// Everything the system could have seen, not just the last value.
    private final class Watcher: NSObject, @unchecked Sendable {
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

    @Test func saysHowMuchArrived() {
        let us = Locale(identifier: "en_US")
        #expect(SystemProgress.text(done: 2_500_000_000, of: 6_000_000_000, locale: us) == "41% · 2.5 GB / 6 GB")
        #expect(SystemProgress.text(done: 5_999_999_999, of: 6_000_000_000, locale: us)?.hasPrefix("99%") == true)
        #expect(SystemProgress.text(done: 0, of: 0, locale: us) == nil)
        // Every language writes numbers its own way.
        #expect(SystemProgress.text(done: 1_500_000, of: 3_000_000, locale: Locale(identifier: "de_DE"))?.contains("1,5") == true)
    }
}
