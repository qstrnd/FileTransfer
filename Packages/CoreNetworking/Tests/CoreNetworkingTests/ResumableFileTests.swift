@testable import CoreNetworking
import Foundation
import Testing

struct ResumableFileTests {
    private func file() -> ResumableFile {
        ResumableFile(url: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    }

    @Test func continuesAfterAnInterruption() throws {
        let file = file()
        defer { file.remove() }
        let first = try file.begin(at: 0)
        try file.write(Data("hello wo".utf8), attempt: first)
        file.end(attempt: first)
        #expect(file.received == 8)
        // From before what arrived: the rest is written again.
        let second = try file.begin(at: 6)
        try file.write(Data("world".utf8), attempt: second)
        file.end(attempt: second)
        #expect(try Data(contentsOf: file.url) == Data("hello world".utf8))
    }

    @Test func aGapIsRefused() throws {
        let file = file()
        #expect(throws: ResumableFile.Gap.self) { try file.begin(at: 1) }
    }

    @Test func anOlderConnectionCantWriteAnymore() throws {
        let file = file()
        defer { file.remove() }
        let old = try file.begin(at: 0)
        let new = try file.begin(at: 0)
        #expect(throws: ResumableFile.Superseded.self) { try file.write(Data("old".utf8), attempt: old) }
        try file.write(Data("new".utf8), attempt: new)
        file.end(attempt: old)
        try file.write(Data("!".utf8), attempt: new)
        file.end(attempt: new)
        #expect(try Data(contentsOf: file.url) == Data("new!".utf8))
    }
}
