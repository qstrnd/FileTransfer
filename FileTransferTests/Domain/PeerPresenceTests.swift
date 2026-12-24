import Foundation
import Testing
@testable import FileTransfer

struct PeerPresenceTests {
    let fox = Peer(displayName: "🦊 Fox", deviceID: UUID())
    let owl = Peer(displayName: "🦉 Owl", deviceID: UUID())

    @Test func peerSeenAfterScanStartIsPresent() {
        var presence = PeerPresence()
        let scanStart = Date(timeIntervalSince1970: 100)
        presence.markSeen(fox, at: Date(timeIntervalSince1970: 50))
        presence.markSeen(owl, at: Date(timeIntervalSince1970: 50))
        presence.markSeen(fox, at: Date(timeIntervalSince1970: 101))
        #expect(presence.peersNotSeen(since: scanStart, among: [fox, owl]) == [owl])
    }

    @Test func peerSeenExactlyAtScanStartIsPresent() {
        var presence = PeerPresence()
        let scanStart = Date(timeIntervalSince1970: 100)
        presence.markSeen(fox, at: scanStart)
        #expect(presence.peersNotSeen(since: scanStart, among: [fox]).isEmpty)
    }

    @Test func forgottenOrUnknownPeerIsNotSeen() {
        var presence = PeerPresence()
        presence.markSeen(fox, at: Date(timeIntervalSince1970: 200))
        presence.forget(fox)
        #expect(presence.peersNotSeen(since: Date(timeIntervalSince1970: 100), among: [fox, owl]) == [fox, owl])
    }

    @Test func earlierNamesMatchSameDeviceOnly() {
        let device = UUID()
        let old = Peer(displayName: "🦊 Old Name", deviceID: device)
        let new = Peer(displayName: "🦉 New Name", deviceID: device)
        #expect(PeerPresence.earlierNames(of: new, in: [old, fox, new]) == [old])
        #expect(PeerPresence.earlierNames(of: Peer(displayName: "x", deviceID: nil), in: [old]).isEmpty)
    }

    @Test func connectedPeersComeFirst_andTheRestKeepTheirOrder() {
        let peers = ["🦊 A", "🐬 B", "🦉 C", "🌈 D"].map { Peer(displayName: $0) }
        let ordered = PeerPresence.connectedFirst(peers) { $0 == peers[2] || $0 == peers[3] }
        #expect(ordered == [peers[2], peers[3], peers[0], peers[1]])
    }
}
