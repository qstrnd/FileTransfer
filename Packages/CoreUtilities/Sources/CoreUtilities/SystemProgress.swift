import Foundation

/// What the system shows of the running transfers, through the `Progress` it
/// watches.
///
/// The system takes a progress that is full, even for a moment, as finished,
/// and marks the transfer as done. The bytes on the way go up and down as
/// transfers start, pause and end, so they can't be handed over as they are:
/// this shows a share of a total that never changes, and it's only full once
/// `finish()` was called.
public nonisolated struct SystemProgress {
    private static let units: Int64 = 1_000_000
    private let progress: Progress

    public init(_ progress: Progress) {
        self.progress = progress
        progress.totalUnitCount = Self.units
    }

    /// Nothing on the way isn't the end: the next transfer may follow at once.
    public func show(done: Int64, of total: Int64) {
        guard total > 0 else { return }
        let share = Double(max(0, done)) / Double(total)
        progress.completedUnitCount = min(Self.units - 1, Int64(share * Double(Self.units)))
    }

    /// "42% · 2.5 GB / 6 GB". The system's display has a bar, but no numbers.
    /// Nil when nothing is on the way.
    public static func text(done: Int64, of total: Int64, locale: Locale = .current) -> String? {
        guard total > 0 else { return nil }
        let done = min(max(0, done), total)
        // Rounded down: 100% only when everything is there.
        let percent = (done * 100 / total).formatted(.percent.locale(locale))
        let size = ByteCountFormatStyle(style: .file, locale: locale)
        return "\(percent) · \(size.format(done)) / \(size.format(total))"
    }

    public func finish() { progress.completedUnitCount = Self.units }
}
