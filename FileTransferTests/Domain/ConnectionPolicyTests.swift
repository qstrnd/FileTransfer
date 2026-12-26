@testable import Domain
@testable import FileTransfer
import Foundation
@testable import Storage
import Testing
@testable import TransferFeature

@MainActor
struct ConnectionPolicyTests {

    // MARK: - canInitiate

    @Test func canInitiate_fromIdle() {
        #expect(ConnectionPolicy.canInitiate(from: .idle) == true)
    }

    @Test func canInitiate_fromRejected() {
        // Rule 2: a declined peer must remain connectable.
        #expect(ConnectionPolicy.canInitiate(from: .rejected) == true)
    }

    @Test func cannotInitiate_fromConnecting() {
        #expect(ConnectionPolicy.canInitiate(from: .connecting) == false)
    }

    @Test func cannotInitiate_fromConnected() {
        #expect(ConnectionPolicy.canInitiate(from: .connected) == false)
    }

    // MARK: - Known devices

    private let id = UUID()
    private func history(key: String?) -> InMemoryConnectionHistoryStore {
        let history = InMemoryConnectionHistoryStore()
        history.record(ConnectionRecord(deviceID: id, displayName: "🐟 Fish", lastConnected: .now, keyFingerprint: key))
        return history
    }
    private func fish(key: String?) -> Peer { Peer(displayName: "🐟 Fish", deviceID: id, keyFingerprint: key) }

    @Test func isKnown_needsTheSameKey() {
        #expect(ConnectionPolicy.isKnown(fish(key: "a"), history: history(key: "a")))
        #expect(!ConnectionPolicy.isKnown(fish(key: "b"), history: history(key: "a")))
        #expect(!ConnectionPolicy.isKnown(fish(key: nil), history: history(key: "a")))
    }

    @Test func isKnown_isFalseForADeviceAcceptedBeforeKeysExisted() {
        #expect(!ConnectionPolicy.isKnown(fish(key: "a"), history: history(key: nil)))
        #expect(!ConnectionPolicy.isKnown(fish(key: nil), history: history(key: nil)))
        #expect(!ConnectionPolicy.canReconnect(to: fish(key: nil), history: history(key: nil)))
    }

    @Test func isKnown_isFalseForAStrangerOrANameAlone() {
        let stranger = Peer(displayName: "🐟 Fish", deviceID: UUID(), keyFingerprint: "a")
        #expect(!ConnectionPolicy.isKnown(stranger, history: history(key: "a")))
        #expect(!ConnectionPolicy.isKnown(Peer(displayName: "🐟 Fish", keyFingerprint: "a"), history: history(key: "a")))
    }

    @Test func onlyTrusted_letsInOnlyTrustedDevices() {
        let history = history(key: "a")
        let proven = fish(key: "a"), found = fish(key: nil)
        #expect(ConnectionPolicy.letsIn(proven, choice: .known, history: history))
        #expect(ConnectionPolicy.connectsByItself(to: found, choice: .known, history: history))
        #expect(!ConnectionPolicy.letsIn(proven, choice: .trusted, history: history))
        #expect(!ConnectionPolicy.connectsByItself(to: found, choice: .trusted, history: history))
        #expect(!history.trust(fish(key: "b")) && !history.trust(found))
        #expect(history.trust(proven))
        #expect(ConnectionPolicy.letsIn(proven, choice: .trusted, history: history))
        #expect(ConnectionPolicy.connectsByItself(to: found, choice: .trusted, history: history))
        #expect(!ConnectionPolicy.letsIn(fish(key: "b"), choice: .trusted, history: history))
        #expect(!ConnectionPolicy.letsIn(proven, choice: .off, history: history))
        #expect(!ConnectionPolicy.connectsByItself(to: found, choice: .off, history: history))
    }

    /// Whoever let only trusted devices in doesn't get more connections now
    /// that there are none.
    @Test func withoutTrustedDevices_onlyTrustedCountsAsOff() {
        #expect(AutoConnect.available == (TransferFeatureFlags.trustedDevices ? [.known, .trusted, .off] : [.known, .off]))
        #expect(AutoConnect.effective(.trusted) == (TransferFeatureFlags.trustedDevices ? .trusted : .off))
        #expect(AutoConnect.effective(.known) == .known)
        #expect(AutoConnect.effective(.off) == .off)
    }

    @Test func trustGoesWithTheKey() {
        let history = history(key: "a")
        _ = history.trust(fish(key: "a"))
        history.record(peer: fish(key: "a"))
        history.recordSend(to: [fish(key: nil)])
        #expect(history.isTrusted(id))
        history.record(peer: fish(key: "b"))
        #expect(!history.isTrusted(id))
        _ = history.trust(fish(key: "b"))
        history.forgetKey(of: id)
        #expect(!history.isTrusted(id))
        history.remove(id)
        #expect(history.allRecords().isEmpty)
    }

    @Test func canReconnect_onceAKeyIsSaved() {
        #expect(ConnectionPolicy.canReconnect(to: fish(key: nil), history: history(key: "a")))
        #expect(!ConnectionPolicy.canReconnect(to: Peer(displayName: "🐟 Fish"), history: history(key: "a")))
    }
}
