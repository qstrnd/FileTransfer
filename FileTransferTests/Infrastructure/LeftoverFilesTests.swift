@testable import DataExchange
import Foundation
import Testing

struct LeftoverFilesTests {
    @Test func onlyWhatArrivedAndWasNeverHandedOverGoes() throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        // The last two wait to be sent.
        for name in ["http_recv_a_0.mov", "browser_b.jpg", "peer_recv_c.bin", "fp_d_report.pdf", "drop_e"] {
            try Data("x".utf8).write(to: folder.appending(path: name))
        }
        LeftoverFiles.remove(from: folder)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == ["drop_e", "fp_d_report.pdf"])
    }
}
