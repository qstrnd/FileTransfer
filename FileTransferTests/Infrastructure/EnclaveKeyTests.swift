@testable import CoreNetworking
import CryptoKit
@testable import DataExchange
@testable import Domain
import Foundation
import Security
import Testing

/// With a key that never leaves the Secure Enclave.
@MainActor struct EnclaveKeyTests {
    private let storage = KeychainDeviceKey(service: "test.\(UUID().uuidString)")

    /// The Keychain refuses an app that isn't signed, as on CI.
    nonisolated private static let hasKeychain: Bool = {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword, kSecAttrService: "test.\(UUID().uuidString)", kSecUseDataProtectionKeychain: true,
        ]
        return SecItemCopyMatching(query as CFDictionary, nil) != errSecMissingEntitlement
    }()

    @Test(.enabled(if: SecureEnclave.isAvailable && hasKeychain))
    func itsMadeOnceAndFoundAgain() throws {
        defer { storage.remove() }
        _ = try #require(storage.makeInEnclave())
        let first = try #require(DeviceCertificateStore(storage: storage, name: "Test").certificate)
        #expect(DeviceCertificateStore(storage: storage, name: "Test").certificate?.fingerprint == first.fingerprint)
    }

    /// Those who know the device by it would have to be asked again otherwise.
    @Test(.enabled(if: hasKeychain))
    func anExistingKeyStays() throws {
        defer { storage.remove() }
        let key = P256.Signing.PrivateKey()
        #expect(storage.save(key))
        #expect(DeviceCertificateStore(storage: storage, name: "Test").certificate?.fingerprint
            == DeviceCertificate(key: key, name: "Test")?.fingerprint)
    }

    @Test(.enabled(if: SecureEnclave.isAvailable))
    func devicesConnectWithIt() async throws {
        let other = KeychainDeviceKey(service: "test.\(UUID().uuidString)")
        defer { storage.remove(); other.remove() }
        let fox = NetworkNearbyServiceTests.Device("🦊 Fox", certificate: DeviceCertificateStore(storage: storage, name: "Test").certificate)
        let owl = NetworkNearbyServiceTests.Device("🦉 Owl", certificate: DeviceCertificateStore(storage: other, name: "Test").certificate)
        defer { fox.service.stop(); owl.service.stop() }
        owl.acceptsAll = true
        await fox.finds(owl)
        fox.service.connect(to: owl.peer, isReconnect: false)
        #expect(await NetworkNearbyServiceTests.wait { fox.events.last == "connected 🦉 Owl" && owl.events.last == "connected 🦊 Fox" })
    }
}
