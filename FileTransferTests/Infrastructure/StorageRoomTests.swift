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

    /// Those on their way are part of what the file still needs.
    @Test func piecesOfOneFileAreCountedOnce() {
        let first = room.claim(30, whole: 90, of: "film"), second = room.claim(30, whole: 90, of: "film")
        #expect(first != nil && second != nil)
        let third = room.claim(30, whole: 90, of: "film")
        #expect(third != nil)
        #expect(room.claim(20, of: "other") == nil, "the rest is taken")
        #expect(room.claim(20, whole: 110, of: "film") == nil)
        // Pieces that say too little about their file still can't fill it up.
        #expect(room.claim(20, whole: 20, of: "film") == nil)
        withExtendedLifetime((first, second, third)) {}
    }

    @Test func aFinishedPieceMakesRoomForOthers() {
        do {
            let piece = room.claim(60, whole: 60, of: "film")
            piece?.wrote(20)
            #expect(room.claim(70, whole: 70, of: "other") == nil)
        }
        #expect(room.claim(100, whole: 100, of: "other") != nil)
    }

    @Test func aPieceOfAFileThatDoesntFitIsRefused() {
        #expect(room.claim(10, whole: 200) == nil)
        #expect(room.claim(-1) == nil)
        #expect(room.claim(.max) == nil)
        #expect(StorageRoom(available: { nil }).claim(.max) == nil)
    }
}
