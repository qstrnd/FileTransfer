@testable import Domain
@testable import FileTransfer
import Foundation
@testable import ShareHandoff
@testable import Storage
import Testing
@testable import TransferFeature

@MainActor
struct ConnectionHistoryTests {

    // Isolated UserDefaults suite per test to avoid cross-test contamination.
    private func makeStore() -> (UserDefaultsConnectionHistoryStore, UserDefaults) {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        return (UserDefaultsConnectionHistoryStore(defaults: defaults), defaults)
    }

    @Test func startsEmpty() {
        let (store, _) = makeStore()
        #expect(store.allRecords().isEmpty)
    }

    @Test func recordsConnection() {
        let (store, _) = makeStore()
        let id = UUID()
        store.record(ConnectionRecord(deviceID: id, displayName: "🦁 Lion", lastConnected: .now))
        #expect(store.allRecords().count == 1)
        #expect(store.allRecords().first?.deviceID == id)
    }

    @Test func hasConnected_returnsTrueAfterRecord() {
        let (store, _) = makeStore()
        let id = UUID()
        store.record(ConnectionRecord(deviceID: id, displayName: "🐟 Fish", lastConnected: .now))
        #expect(store.hasConnected(to: id) == true)
    }

    @Test func hasConnected_returnsFalseForUnknownDevice() {
        let (store, _) = makeStore()
        #expect(store.hasConnected(to: UUID()) == false)
    }

    @Test func deduplicates_sameDeviceID() {
        let (store, _) = makeStore()
        let id = UUID()
        let t1 = Date(timeIntervalSinceNow: -60)
        let t2 = Date.now
        store.record(ConnectionRecord(deviceID: id, displayName: "Old Name", lastConnected: t1))
        store.record(ConnectionRecord(deviceID: id, displayName: "New Name", lastConnected: t2))
        #expect(store.allRecords().count == 1)
        #expect(store.allRecords().first?.displayName == "New Name")
        #expect(store.allRecords().first?.lastConnected == t2)
    }

    @Test func persistsAcrossStoreInstances() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let id = UUID()
        UserDefaultsConnectionHistoryStore(defaults: defaults)
            .record(ConnectionRecord(deviceID: id, displayName: "🦊 Fox", lastConnected: .now))
        let fresh = UserDefaultsConnectionHistoryStore(defaults: defaults)
        #expect(fresh.hasConnected(to: id) == true)
    }

    @Test func recordPeer_convenience_storesDeviceID() {
        let (store, _) = makeStore()
        let id = UUID()
        let peer = Peer(displayName: "🐺 Wolf", deviceID: id)
        store.record(peer: peer)
        #expect(store.hasConnected(to: id) == true)
    }

    @Test func recordPeer_ignoresPeerWithoutDeviceID() {
        let (store, _) = makeStore()
        let peer = Peer(displayName: "🐺 Wolf", deviceID: nil)
        store.record(peer: peer)
        #expect(store.allRecords().isEmpty)
    }
}

// MARK: - Last recipient (quick resend)

@MainActor
struct LastRecipientHistoryTests {

    private func makeStore() -> UserDefaultsConnectionHistoryStore {
        UserDefaultsConnectionHistoryStore(defaults: UserDefaults(suiteName: UUID().uuidString)!)
    }

    @Test func noSends_noLastRecipient() {
        let store = makeStore()
        store.record(peer: Peer(displayName: "🦊 Fox", deviceID: UUID()))
        #expect(store.lastSendRecord() == nil)
    }

    @Test func latestSendWins() {
        let store = makeStore()
        let fox = Peer(displayName: "🦊 Fox", deviceID: UUID())
        let bear = Peer(displayName: "🐻 Bear", deviceID: UUID())
        store.recordSend(to: [fox], at: Date(timeIntervalSince1970: 100))
        store.recordSend(to: [bear], at: Date(timeIntervalSince1970: 200))
        #expect(store.lastSendRecord()?.deviceID == bear.deviceID)
        store.recordSend(to: [fox], at: Date(timeIntervalSince1970: 300))
        #expect(store.lastSendRecord()?.deviceID == fox.deviceID)
    }

    @Test func groupSend_mostRecentlyConnectedWins() {
        let store = makeStore()
        let fox = Peer(displayName: "🦊 Fox", deviceID: UUID())
        let bear = Peer(displayName: "🐻 Bear", deviceID: UUID())
        store.record(peer: fox, connectedAt: Date(timeIntervalSince1970: 10))
        store.record(peer: bear, connectedAt: Date(timeIntervalSince1970: 20))
        store.recordSend(to: [fox, bear], at: Date(timeIntervalSince1970: 100))
        #expect(store.lastSendRecord()?.deviceID == bear.deviceID)
    }

    @Test func reconnecting_keepsLastSent() {
        let store = makeStore()
        let fox = Peer(displayName: "🦊 Fox", deviceID: UUID())
        let sentAt = Date(timeIntervalSince1970: 100)
        store.recordSend(to: [fox], at: sentAt)
        store.record(peer: fox, connectedAt: Date(timeIntervalSince1970: 200))
        #expect(store.lastSendRecord()?.lastSent == sentAt)
        #expect(store.lastSendRecord()?.lastConnected == Date(timeIntervalSince1970: 200))
    }

    @Test func peerWithoutDeviceID_isSkipped() {
        let store = makeStore()
        store.recordSend(to: [Peer(displayName: "👴 Legacy")])
        #expect(store.allRecords().isEmpty)
    }

    @Test func recordsSavedBeforeLastSent_stillDecode() throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let id = UUID()
        let legacy = #"[{"deviceID":"\#(id.uuidString)","displayName":"🦊 Fox","lastConnected":0}]"#
        defaults.set(Data(legacy.utf8), forKey: "ft.connectionHistory.records")
        let store = UserDefaultsConnectionHistoryStore(defaults: defaults)
        #expect(store.hasConnected(to: id))
        #expect(store.allRecords().first?.lastSent == nil)
    }

    @Test func sendingKeepsTheKey_andForgettingDropsOnlyTheKey() {
        let store = InMemoryConnectionHistoryStore(), id = UUID()
        store.record(peer: Peer(displayName: "🦊 Fox", deviceID: id, keyFingerprint: "a"))
        store.recordSend(to: [Peer(displayName: "🦊 Fox", deviceID: id)])
        #expect(store.keyFingerprint(for: id) == "a")
        store.forgetKey(of: id)
        #expect(store.keyFingerprint(for: id) == nil && store.hasConnected(to: id))
    }

    @Test func recordsFromBeforeKeysStillLoad() throws {
        let json = #"[{"deviceID":"5CE2A210-0000-4000-8000-000000000001","displayName":"🦊 Fox","lastConnected":0}]"#
        let records = try JSONDecoder().decode([ConnectionRecord].self, from: Data(json.utf8))
        #expect(records.first?.keyFingerprint == nil && records.first?.displayName == "🦊 Fox")
    }
}
