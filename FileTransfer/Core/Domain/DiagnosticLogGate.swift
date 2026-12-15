import Foundation

/// Port for the app's diagnostic log: keeps what the app logged on disk across
/// launches and hands it over as one file when the user asks to send it.
protocol DiagnosticLogGate: Sendable {
    /// Persists everything logged since the last call, so it survives the
    /// process being suspended or killed. Cheap to call repeatedly.
    func archiveCurrentSession() async
    /// Archives the current session, then writes all retained logs into a
    /// single text file and returns its location.
    func exportLogs() async throws -> URL
}
