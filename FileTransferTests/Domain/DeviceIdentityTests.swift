@testable import CoreSystem
@testable import DataExchange
@testable import Domain
@testable import FileTransfer
import Foundation
@testable import Storage
import Testing

struct DeviceIdentityTests {
    private let key = "00112233445566778899aabbccddeeff" + String(repeating: "0", count: 32)

    @Test func theIDComesFromTheKey() {
        #expect(UUID(deviceKey: key)?.uuidString == "00112233-4455-6677-8899-AABBCCDDEEFF")
        for bad in ["", "key", String(key.dropLast()), "zz" + key.dropFirst(2)] { #expect(UUID(deviceKey: bad) == nil) }
    }

    @Test func anAnnouncementIsRecognisedOnlyByWhoKnowsTheDevice() throws {
        let fox = UUID(), owl = UUID()
        let announced = DeviceAnnouncement(of: fox)
        let seen = try #require(DeviceAnnouncement(instance: announced.instance))
        #expect(seen == announced && seen.temporaryID == announced.temporaryID)
        #expect(seen.isFrom(fox) && !seen.isFrom(owl))
        #expect(seen.temporaryID != fox)
        // Nothing in it stays the same from one time to the next.
        let again = DeviceAnnouncement(of: fox)
        #expect(again.instance.prefix(16) != seen.instance.prefix(16) && again.instance.suffix(16) != seen.instance.suffix(16))
        #expect(again.temporaryID != seen.temporaryID)
    }

    @Test func otherNamesOnTheNetworkAreIgnored() {
        for name in ["", UUID().uuidString, "lnp-\(UUID().uuidString)", String(repeating: "g", count: 32), String(repeating: "é", count: 16)] {
            #expect(DeviceAnnouncement(instance: name) == nil)
        }
    }

    /// Earlier versions made up an ID for each installation.
    @Test @MainActor func knownDevicesOfEarlierVersionsStayKnown() throws {
        let suite = UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let old = [
            ConnectionRecord(deviceID: UUID(), displayName: "🦊 Old", lastConnected: .distantPast, keyFingerprint: key),
            ConnectionRecord(deviceID: UUID(), displayName: "🦊 Fox", lastConnected: .now, lastSent: .now, keyFingerprint: key),
            ConnectionRecord(deviceID: UUID(), displayName: "🐬 Before keys", lastConnected: .now),
        ]
        defaults.set(try JSONEncoder().encode(old), forKey: "ft.connectionHistory.records")
        let records = UserDefaultsConnectionHistoryStore(defaults: defaults).allRecords()
        let fox = try #require(records.first { $0.deviceID == UUID(deviceKey: key) })
        #expect(fox.displayName == "🦊 Fox" && fox.lastSent != nil && fox.keyFingerprint == key)
        #expect(records.count == 2)
        // Widgets and shortcuts still ask for it by the old ones.
        #expect(old[..<2].allSatisfy { fox.wasCalled($0.deviceID) } && fox.wasCalled(fox.deviceID) && !fox.wasCalled(old[2].deviceID))

        let store = UserDefaultsConnectionHistoryStore(defaults: defaults)
        let peer = Peer(displayName: "🦊 New name", deviceID: fox.deviceID, keyFingerprint: key)
        store.record(peer: peer)
        store.recordSend(to: [peer])
        #expect(store.allRecords().first { $0.wasCalled(old[0].deviceID) }?.displayName == "🦊 New name")
    }
}

struct MacEntitlementsTests {
    /// Without it the Keychain refuses the Mac app, which then has another key,
    /// and is another device, at every start. Only a signed Mac build shows it.
    @Test func theMacAppMayUseTheKeychain() throws {
        let file = URL(filePath: #filePath).appending(path: "../../../FileTransfer/FileTransfer-macOS.entitlements").standardized
        let entitlements = try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil) as? [String: Any]
        #expect(entitlements?["keychain-access-groups"] as? [String] == ["$(AppIdentifierPrefix)com.qstrnd.FileTransfer"])
    }
}

struct MacNameFromHostNameTests {
    @Test func stripsDomainAndHyphens() {
        #expect(DeviceInfo.macName(fromHostName: "Andys-MacBook-Pro.local") == "Andys MacBook Pro")
    }

    @Test func capitalizesLowercaseHostNamesWithProductSpellings() {
        // What Catalyst actually reports.
        #expect(DeviceInfo.macName(fromHostName: "andys-virtual-machine.local") == "Andys Virtual Machine")
        #expect(DeviceInfo.macName(fromHostName: "andys-macbook-pro.local") == "Andys MacBook Pro")
    }

    @Test func fallsBackToMacForUnusableNames() {
        #expect(DeviceInfo.macName(fromHostName: "") == "Mac")
        #expect(DeviceInfo.macName(fromHostName: "localhost") == "Mac")
        #expect(DeviceInfo.macName(fromHostName: "192.168.1.4") == "Mac")
    }
}
