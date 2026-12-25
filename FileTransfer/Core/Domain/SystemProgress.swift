import Foundation

/// What the system shows of the running transfers, through the `Progress` it
/// watches.
///
/// The system takes a progress that is full, even for a moment, as finished,
/// and marks the transfer as done. The bytes on the way go up and down as
/// transfers start, pause and end, so they can't be handed over as they are:
/// this shows a share of a total that never changes, and it's only full once
/// `finish()` was called.
nonisolated struct SystemProgress {
    private static let units: Int64 = 1_000_000
    private let progress: Progress

    init(_ progress: Progress) {
        self.progress = progress
        progress.totalUnitCount = Self.units
    }

    /// Nothing on the way isn't the end: the next transfer may follow at once.
    func show(done: Int64, of total: Int64) {
        guard total > 0 else { return }
        let share = Double(max(0, done)) / Double(total)
        progress.completedUnitCount = min(Self.units - 1, Int64(share * Double(Self.units)))
    }

    func finish() { progress.completedUnitCount = Self.units }
}
