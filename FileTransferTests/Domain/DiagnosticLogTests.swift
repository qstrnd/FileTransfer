import Testing
import Foundation
import OSLog
@testable import FileTransfer

@MainActor
struct DiagnosticLogTests {

    private func tempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func formatsALine() {
        let line = OSLogDiagnosticLogService.line(
            date: Date(timeIntervalSince1970: 0), level: "INFO", category: "MPC", message: "connected"
        )
        #expect(line == "1970-01-01T00:00:00.000Z [INFO] [MPC] connected")
    }

    @Test func mapsLevels() {
        #expect(OSLogDiagnosticLogService.label(for: .error) == "ERROR")
        #expect(OSLogDiagnosticLogService.label(for: .fault) == "FAULT")
        #expect(OSLogDiagnosticLogService.label(for: .debug) == "DEBUG")
    }

    @Test func appendCreatesThenAppends() throws {
        let dir = try tempDir()
        let file = dir.appendingPathComponent("a.log")
        try OSLogDiagnosticLogService.append("one\n", to: file, creating: dir)
        try OSLogDiagnosticLogService.append("two\n", to: file, creating: dir)
        #expect(try String(contentsOf: file, encoding: .utf8) == "one\ntwo\n")
    }

    @Test func pruneRemovesOnlyOldLogFiles() throws {
        let dir = try tempDir()
        let old = dir.appendingPathComponent("session-1.log")
        let fresh = dir.appendingPathComponent("session-2.log")
        try "x".write(to: old, atomically: true, encoding: .utf8)
        try "y".write(to: fresh, atomically: true, encoding: .utf8)
        let now = Date()
        try FileManager.default.setAttributes(
            [.modificationDate: now.addingTimeInterval(-8 * 24 * 3600)], ofItemAtPath: old.path
        )
        OSLogDiagnosticLogService.prune(directory: dir, olderThan: 7, now: now)
        #expect(OSLogDiagnosticLogService.logFiles(in: dir).map(\.lastPathComponent) == ["session-2.log"])
    }

    @Test func exportIncludesWhatWasLogged() async throws {
        let marker = "export-test-\(UUID().uuidString)"
        Logger(subsystem: OSLogDiagnosticLogService.subsystem, category: "Test").notice("\(marker, privacy: .public)")
        let service = OSLogDiagnosticLogService(directory: try tempDir())
        let url = try await service.exportLogs()
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(text.contains(marker))
    }
}
