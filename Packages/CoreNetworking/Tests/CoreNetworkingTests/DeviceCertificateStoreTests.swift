import CoreNetworking
import CryptoKit
import Foundation
import Security
import Testing

struct DeviceCertificateStoreTests {
    private final class Storage: DeviceKeyStorage, @unchecked Sendable {
        var state = DeviceKeyRead.none
        var isWritable = true
        private(set) var saves = 0
        var enclaveKey: SecKey?
        func makeInEnclave() -> SecKey? {
            if let enclaveKey { state = .enclaveKey(enclaveKey) }
            return enclaveKey
        }
        func read() -> DeviceKeyRead { state }
        func save(_ key: P256.Signing.PrivateKey) -> Bool {
            saves += 1
            if isWritable { state = .key(key) }
            return isWritable
        }
    }

    private let storage = Storage()

    private func launch() -> DeviceCertificateStore { DeviceCertificateStore(storage: storage, name: "Test") }

    @Test func theKeyIsMadeOnceAndKept() throws {
        let first = launch()
        let fingerprint = try #require(first.certificate).fingerprint
        #expect(first.certificate?.fingerprint == fingerprint)
        #expect(launch().certificate?.fingerprint == fingerprint && storage.saves == 1)
    }

    @Test func theEnclaveComesFirst() throws {
        storage.enclaveKey = SecKeyCreateRandomKey(
            [kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom, kSecAttrKeySizeInBits: 256] as CFDictionary, nil)
        let fingerprint = try #require(launch().certificate).fingerprint
        #expect(launch().certificate?.fingerprint == fingerprint && storage.saves == 0)
    }

    /// Before the first unlock. A made-up key would make this a stranger.
    @Test func aLockedKeyIsWaitedFor() throws {
        let known = P256.Signing.PrivateKey()
        storage.state = .locked
        let store = launch()
        #expect(store.certificate == nil && storage.saves == 0)
        storage.state = .key(known)
        #expect(store.certificate?.fingerprint == DeviceCertificate(key: known, name: "Test")?.fingerprint)
    }

    @Test func aKeyThatCouldntBeSavedIsTriedAgain() throws {
        storage.isWritable = false
        let store = launch()
        let fingerprint = try #require(store.certificate).fingerprint
        storage.isWritable = true
        #expect(store.certificate?.fingerprint == fingerprint)
        #expect(launch().certificate?.fingerprint == fingerprint)
    }

    @Test func anUnreadableKeyIsLeftAlone() {
        storage.state = .failed(-1)
        #expect(launch().certificate != nil && storage.saves == 0)
    }
}
