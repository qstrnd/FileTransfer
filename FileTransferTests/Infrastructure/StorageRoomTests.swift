@testable import DataExchange
import Testing

struct StorageRoomTests {
    private let room = StorageRoom(available: { StorageRoom.reserve + 100 })

    @Test func filesArrivingTogetherAreCountedTogether() {
        let first = room.claim(60)
        #expect(first != nil)
        #expect(room.claim(60) == nil)
        // What's written shows in the free space the system reports.
        first?.wrote(30)
        #expect(room.claim(70) != nil)
    }

    @Test func aClaimIsGivenBack() {
        do { _ = room.claim(100) }
        #expect(room.claim(100) != nil)
    }

    @Test func aPieceOfAFileThatDoesntFitIsRefused() {
        #expect(room.claim(10, whole: 200) == nil)
        #expect(room.claim(-1) == nil)
        #expect(room.claim(.max) == nil)
        #expect(StorageRoom(available: { nil }).claim(.max) == nil)
    }
}
