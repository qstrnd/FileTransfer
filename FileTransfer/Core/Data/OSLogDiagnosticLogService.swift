import Foundation
import OSLog
import UIKit

/// `DiagnosticLogGate` built on the unified logging system the app already
/// writes to (`Logger(subsystem: "com.qstrnd.FileTransfer", …)`).
///
/// iOS only lets a process read its *own current* log via `OSLogStore`, and
/// that buffer is gone after relaunch. So entries are copied into a per-launch
/// file under Application Support/Logs whenever the app backgrounds (and on
/// export); files older than `retentionDays` are pruned. Export concatenates
/// the retained files, newest last, behind a short device/app header.
actor OSLogDiagnosticLogService: DiagnosticLogGate {
    static let shared = OSLogDiagnosticLogService()

    nonisolated static let subsystem = "com.qstrnd.FileTransfer"
    nonisolated private static let retentionDays = 7

    private let directory: URL
    private let sessionFile: URL
    /// Date of the newest entry already written to `sessionFile`.
    private var archivedUpTo: Date?

    init(directory: URL? = nil, launchDate: Date = .now) {
        let base = directory ?? FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs", isDirectory: true)
        self.directory = base
        self.sessionFile = base.appendingPathComponent("session-\(Self.fileStamp(launchDate)).log")
    }

    // MARK: - DiagnosticLogGate

    func archiveCurrentSession() async {
        do {
            let entries = try readNewEntries()
            guard let newest = entries.last?.date else { return }
            let text = entries.map(\.line).joined(separator: "\n") + "\n"
            try Self.append(text, to: sessionFile, creating: directory)
            archivedUpTo = newest
        } catch {
            // Logging must never take the app down; a failed archive only
            // means a gap in the exported log.
        }
        Self.prune(directory: directory, olderThan: Self.retentionDays, now: .now)
    }

    func exportLogs() async throws -> URL {
        await archiveCurrentSession()
        let files = Self.logFiles(in: directory)
        var text = await Self.header()
        for file in files {
            text += "\n===== \(file.lastPathComponent) =====\n"
            text += (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("FileTransfer-logs-\(Self.fileStamp(.now)).txt")
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    // MARK: - Reading

    private struct Entry {
        let date: Date
        let line: String
    }

    private func readNewEntries() throws -> [Entry] {
        let store = try OSLogStore(scope: .currentProcessIdentifier)
        let start = archivedUpTo.map { store.position(date: $0) }
        let predicate = NSPredicate(format: "subsystem == %@", Self.subsystem)
        let raw = try start.map { try store.getEntries(at: $0, matching: predicate) }
            ?? store.getEntries(matching: predicate)
        return raw.compactMap { entry -> Entry? in
            guard let log = entry as? OSLogEntryLog else { return nil }
            // `position(date:)` is inclusive; skip what was already written.
            if let archivedUpTo, log.date <= archivedUpTo { return nil }
            return Entry(
                date: log.date,
                line: Self.line(date: log.date, level: Self.label(for: log.level),
                                category: log.category, message: log.composedMessage)
            )
        }
    }

    // MARK: - Pure helpers (internal for tests)

    nonisolated static func line(date: Date, level: String, category: String, message: String) -> String {
        "\(date.formatted(timestampStyle)) [\(level)] [\(category)] \(message)"
    }

    nonisolated static func label(for level: OSLogEntryLog.Level) -> String {
        switch level {
        case .debug:     "DEBUG"
        case .info:      "INFO"
        case .notice:    "NOTICE"
        case .error:     "ERROR"
        case .fault:     "FAULT"
        case .undefined: "LOG"
        @unknown default: "LOG"
        }
    }

    /// Log files in `directory`, oldest first (names sort by launch time).
    nonisolated static func logFiles(in directory: URL) -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil
        )) ?? []
        return urls.filter { $0.pathExtension == "log" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Deletes log files last modified more than `days` days before `now`.
    nonisolated static func prune(directory: URL, olderThan days: Int, now: Date) {
        let cutoff = now.addingTimeInterval(-Double(days) * 24 * 3600)
        for url in logFiles(in: directory) {
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate ?? now
            if modified < cutoff { try? FileManager.default.removeItem(at: url) }
        }
    }

    nonisolated static func append(_ text: String, to file: URL, creating directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = Data(text.utf8)
        if let handle = try? FileHandle(forWritingTo: file) {
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: data)
        } else {
            try data.write(to: file, options: .atomic)
        }
    }

    nonisolated static func fileStamp(_ date: Date) -> String {
        date.formatted(fileStampStyle)
    }

    @MainActor
    private static func header() -> String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        let device = UIDevice.current
        return """
        FileTransfer \(version) (\(build))
        \(device.systemName) \(device.systemVersion), \(device.model)
        Exported \(Date.now.formatted(timestampStyle))

        """
    }

    nonisolated private static let timestampStyle =
        Date.ISO8601FormatStyle(includingFractionalSeconds: true)

    /// "20261215T104512Z" — sortable, filename-safe.
    nonisolated private static let fileStampStyle = Date.ISO8601FormatStyle()
        .year().month().day()
        .dateSeparator(.omitted)
        .time(includingFractionalSeconds: false)
        .timeSeparator(.omitted)
}
