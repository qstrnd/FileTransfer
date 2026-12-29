@testable import CoreUtilities
@testable import DataExchange
@testable import Domain
@testable import FileTransfer
import Foundation
import Testing
@testable import TransferFeature

struct PartialTransferStoreTests {
    private let folder = URL.temporaryDirectory.appending(path: "partial_\(UUID().uuidString)")
    private let sender = TransferHTTPHeaders.Sender(deviceID: UUID(), displayName: "🦊 Fox")
    private let digest = String(repeating: "a", count: 64)

    private func info(_ index: Int = 0, of total: Int = 1, kind: MediaFileKind = .regular) -> IncomingTransferItemInfo {
        IncomingTransferItemInfo(
            transferID: "t1", index: index, total: total, payload: .media, kind: kind, fileName: "a", fileExtension: "jpg")
    }

    private func begin(
        _ store: PartialTransferStore, _ info: IncomingTransferItemInfo, size: Int64 = 100, part: Range<Int64>? = nil,
        canResume: Bool = true
    ) throws -> PartialTransferStore.Reception {
        try store.begin(
            info, from: sender, sha256Hex: digest, size: size,
            part: part.map { FilePart(range: $0, size: size, sha256Hex: digest) }, canResume: canResume, tokenDigest: UploadProof.digest(of: "token"))
    }

    /// Lets an item arrive in full.
    private func deliver(_ info: IncomingTransferItemInfo, to store: PartialTransferStore) throws -> PartialTransferStore.Finished? {
        guard case .write(let url, _) = try begin(store, info) else { return nil }
        try Data(repeating: 1, count: 100).write(to: url)
        _ = store.add(0..<100, to: info.itemKey, from: sender.deviceID)
        #expect(store.takeForChecking(info.itemKey, from: sender.deviceID) != .no)
        return store.checked(info.itemKey, from: sender.deviceID, isRight: true)
    }

    @Test func whatArrivedSurvivesARestart() throws {
        let first = PartialTransferStore(folder: folder)
        guard case .write = try begin(first, info()) else { Issue.record("refused"); return }
        #expect(first.add(0..<40, to: "t1/0/regular", from: sender.deviceID) == 40)
        first.pause("t1/0/regular", from: sender.deviceID)

        let second = PartialTransferStore(folder: folder)
        #expect(second.missing(of: "t1/0/regular", sha256Hex: digest, size: 100, from: sender.deviceID)
            == .missing(ByteRangeSet([40..<100])))
        #expect(second.isAuthorized(token: "token", for: "t1", from: sender.deviceID))
        #expect(!second.isAuthorized(token: "other", for: "t1", from: sender.deviceID))
        #expect(!second.isAuthorized(token: "token", for: "t1", from: UUID()), "only for who began it")
        // The whole file again would be a waste.
        guard case .hasPart = try begin(second, info()) else { Issue.record("started over"); return }
    }

    @Test func anOlderSenderStartsOver() throws {
        let store = PartialTransferStore(folder: folder)
        _ = try begin(store, info())
        _ = store.add(0..<40, to: "t1/0/regular", from: sender.deviceID)
        guard case .write = try begin(store, info(), canResume: false) else { Issue.record("refused"); return }
        #expect(store.receivedCount(of: "t1/0/regular", from: sender.deviceID) == 0)
    }

    @Test func anotherFileUnderTheSameKeyStartsOver() throws {
        let store = PartialTransferStore(folder: folder)
        _ = try begin(store, info())
        _ = store.add(0..<40, to: "t1/0/regular", from: sender.deviceID)
        #expect(store.missing(of: "t1/0/regular", sha256Hex: digest, size: 101, from: sender.deviceID)
            == .missing(ByteRangeSet([0..<101])))
    }

    @Test func aFileThatFailsTheCheckHasToComeAgain() throws {
        let store = PartialTransferStore(folder: folder)
        _ = try begin(store, info())
        _ = store.add(0..<100, to: "t1/0/regular", from: sender.deviceID)
        #expect(store.takeForChecking("t1/0/regular", from: sender.deviceID) != .no)
        #expect(store.takeForChecking("t1/0/regular", from: sender.deviceID) == .no, "checked once")
        #expect(store.checked("t1/0/regular", from: sender.deviceID, isRight: false) == nil)
        #expect(store.missing(of: "t1/0/regular", sha256Hex: digest, size: 100, from: sender.deviceID)
            == .missing(ByteRangeSet([0..<100])))
    }

    /// The items that made it before the app was closed come again with the
    /// next one, exactly once.
    @Test func aBatchThatGoesOnBringsItsEarlierItems() throws {
        let first = PartialTransferStore(folder: folder)
        #expect(try deliver(info(0, of: 2), to: first) != nil)

        let second = PartialTransferStore(folder: folder)
        guard case .write(_, let earlier) = try begin(second, info(1, of: 2)) else { Issue.record("refused"); return }
        #expect(earlier?.map(\.info.index) == [0])
        #expect(earlier.map { $0.allSatisfy { FileManager.default.fileExists(atPath: $0.url.path) } } == true)
        guard case .write(_, let again) = try begin(second, info(1, of: 2)) else { Issue.record("refused"); return }
        #expect(again == nil)
        // Unless the app stopped waiting for it in between.
        #expect(second.setAside("t1"))
        guard case .write(_, let afterwards) = try begin(second, info(1, of: 2)) else { Issue.record("refused"); return }
        #expect(afterwards?.count == 1)
    }

    @Test func aBatchThatWasWholeWhenTheAppEndedIsHandedOver() throws {
        let first = PartialTransferStore(folder: folder)
        _ = try deliver(info(), to: first)
        let second = PartialTransferStore(folder: folder)
        #expect(second.takeLeftOver().map(\.count) == [1])
        #expect(second.takeLeftOver().isEmpty)
        second.finish("t1", from: sender.deviceID)

        let third = PartialTransferStore(folder: folder)
        #expect(third.takeLeftOver().isEmpty)
        guard case .alreadyComplete = try begin(third, info()) else { Issue.record("took it twice"); return }
    }

    /// The sender was told about each, so none may be forgotten, even when the
    /// app ends right after, in the middle of noting the next one.
    @Test func everyItemTheSenderWasToldAboutSurvivesARestart() throws {
        let first = PartialTransferStore(folder: folder)
        for index in 0..<20 { #expect(try deliver(info(index, of: 21), to: first) != nil) }
        let place = try #require(FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first)
        let journal = try FileHandle(forWritingTo: place.appending(path: "arrived.jsonl"))
        try journal.seekToEnd()
        try journal.write(contentsOf: Data(#"{"info":{"trans"#.utf8))
        try journal.close()

        let second = PartialTransferStore(folder: folder)
        guard case .write(_, let earlier) = try begin(second, info(20, of: 21)) else { Issue.record("refused"); return }
        #expect(earlier?.map(\.info.index) == Array(0..<20))
        // And the restart left nothing half written.
        let third = PartialTransferStore(folder: folder)
        guard case .alreadyComplete = try begin(third, info(7, of: 21)) else { Issue.record("took it twice"); return }
    }

    @Test func aLivePhotoNeedsItsVideo() throws {
        let store = PartialTransferStore(folder: folder)
        _ = try deliver(info(kind: .livePhotoStill), to: store)
        #expect(!store.isWhole("t1", from: sender.deviceID))
        _ = try deliver(info(kind: .livePhotoVideo), to: store)
        #expect(store.isWhole("t1", from: sender.deviceID))
    }

    @Test func partsAreDeletedAfterADay() throws {
        let store = PartialTransferStore(folder: folder)
        _ = try begin(store, info())
        store.removeExpired(now: .now + PartialTransfer.keptFor - 60)
        #expect(store.isAuthorized(token: "token", for: "t1", from: sender.deviceID))
        store.removeExpired(now: .now + PartialTransfer.keptFor + 60)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }

    /// Its upload token is still good for hearing what arrived.
    @Test func aFinishedBatchTakesNothingMore() throws {
        let store = PartialTransferStore(folder: folder)
        _ = try deliver(info(), to: store)
        store.finish("t1", from: sender.deviceID)
        guard case .alreadyComplete = try begin(store, info()) else { Issue.record("sent again"); return }
        for more in [info(1, of: 2), info(5, of: 9), info(0, kind: .livePhotoVideo)] {
            guard case .refused = try begin(store, more) else { Issue.record("took \(more.itemKey)"); return }
        }
    }

    @Test func aBatchKeepsTheSizeItBeganWith() throws {
        let store = PartialTransferStore(folder: folder)
        _ = try begin(store, info(0, of: 3, kind: .livePhotoStill))
        guard case .refused = try begin(store, info(1, of: 4)) else { Issue.record("grew"); return }
        guard case .refused = try begin(store, info(0, of: 3)) else { Issue.record("two for one place"); return }
        guard case .write = try begin(store, info(0, of: 3, kind: .livePhotoVideo)) else { Issue.record("no video"); return }
        guard case .write = try begin(store, info(1, of: 3)) else { Issue.record("no second"); return }
    }
}
