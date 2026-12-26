@testable import DataExchange
@testable import Domain
import Foundation
import Testing

@MainActor
struct UploadTurnsTests {
    private final class System: FileUploadGate {
        weak var events: (any FileUploadEvents)?
        var started: [String] = []
        func upload(_ request: FileUploadRequest) -> Progress {
            started.append(request.itemKey)
            return Progress()
        }
        func cancelUploads(withPrefix transferID: String) {}
    }

    private let system = System()

    private func upload(_ send: String, _ count: Int, to device: String = "fox", _ turns: UploadTurns) {
        for index in 0..<count {
            _ = turns.upload(FileUploadRequest(
                endpoint: PeerEndpoint(host: "127.0.0.1", port: 1), serverKey: device, fileURL: URL(filePath: "/tmp/x"),
                headers: [:], itemKey: "\(send)/\(index)/regular", expectedBytes: 1))
        }
    }

    @Test func aLoneSendGetsAllOfThem() {
        let turns = UploadTurns(system)
        upload("photos", 10, turns)
        #expect(system.started == (0..<6).map { "photos/\($0)/regular" })
        turns.uploadFinished(itemKey: "photos/2/regular", outcome: .delivered)
        #expect(system.started.last == "photos/6/regular")
    }

    @Test func aSecondSendDoesntWaitForTheFirst() {
        let turns = UploadTurns(system)
        upload("photos", 100, turns)
        upload("note", 1, turns)
        #expect(system.started.last == "note/0/regular")
        // From now on the photos get less, until the note has arrived.
        turns.uploadFinished(itemKey: "photos/0/regular", outcome: .delivered)
        turns.uploadFinished(itemKey: "photos/1/regular", outcome: .delivered)
        #expect(system.started.count == 7)
        turns.uploadFinished(itemKey: "note/0/regular", outcome: .delivered)
        #expect(system.started.count == 7 + 2, "back to six photos at once")
    }

    @Test func sendsShareEquallyAndNoneIsLeftOut() {
        let turns = UploadTurns(system)
        for send in ["a", "b", "c", "d", "e"] { upload(send, 10, turns) }
        for send in ["b", "c", "d", "e"] {
            #expect(system.started.filter { $0.hasPrefix(send) }.count >= UploadTurns.atLeast)
        }
    }

    /// Each device has its own connections.
    @Test func anotherDeviceTakesNothingAway() {
        let turns = UploadTurns(system)
        upload("a", 10, to: "fox", turns)
        upload("b", 10, to: "owl", turns)
        #expect(system.started.count == 12)
    }

    @Test func inTheBackgroundTheSystemHasEverything() {
        let turns = UploadTurns(system)
        upload("photos", 10, turns)
        turns.handsOverAll = true
        #expect(system.started.count == 10)
        upload("note", 10, turns)
        #expect(system.started.count == 20)
    }

    @Test func aCancelledSendMakesRoomAndNeverStarts() {
        let turns = UploadTurns(system)
        upload("photos", 10, turns)
        upload("films", 10, turns)
        turns.cancelUploads(withPrefix: "photos")
        #expect(system.started.filter { $0.hasPrefix("films") }.count == 6)
        turns.handsOverAll = true
        #expect(system.started.filter { $0.hasPrefix("photos") }.count == 6, "the rest never started")
    }
}
