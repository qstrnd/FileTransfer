import CryptoKit
import Foundation
import OSLog
import Security

/// Where the private key is kept.
public nonisolated protocol DeviceKeyStorage: Sendable {
    func read() -> DeviceKeyRead
    /// False when it couldn't be kept.
    func save(_ key: P256.Signing.PrivateKey) -> Bool
}

public nonisolated enum DeviceKeyRead: Sendable {
    case key(P256.Signing.PrivateKey)
    case none
    /// It's there, but can't be read until the device is unlocked for the
    /// first time since it started.
    case locked
    case failed
}

/// This installation's certificate. Its key is made on first use and kept, on
/// this device only.
public nonisolated final class DeviceCertificateStore: @unchecked Sendable {
    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Core", category: "Identity")

    private let storage: any DeviceKeyStorage
    private let name: String
    private let lock = NSLock()
    private var key: P256.Signing.PrivateKey?
    private var isSaved = false
    private var made: DeviceCertificate?

    /// - Parameter name: the certificate's common name.
    public init(storage: any DeviceKeyStorage, name: String) { (self.storage, self.name) = (storage, name) }

    /// Nil while the device wasn't unlocked since it started. Ask again later:
    /// with a key made up for the meantime, this would be another device.
    public var certificate: DeviceCertificate? {
        lock.withLock {
            if let key {
                if !isSaved { save(key) }
                return made
            }
            switch storage.read() {
            case .key(let known): (key, isSaved) = (known, true)
            case .locked: return nil
            case .none: save(P256.Signing.PrivateKey())
            case .failed:
                // It won't get better by waiting. Other devices will ask.
                Self.log.error("key not readable, using a temporary one")
                (key, isSaved) = (P256.Signing.PrivateKey(), true)
            }
            made = key.flatMap { DeviceCertificate(key: $0, name: name) }
            return made
        }
    }

    /// Tried again each time it's needed, so the next launch has the same one.
    private func save(_ new: P256.Signing.PrivateKey) {
        key = new
        isSaved = storage.save(new)
        if !isSaved { Self.log.error("key not saved") }
    }
}

/// Keeps the key in the Keychain under `service`.
public nonisolated struct KeychainDeviceKey: DeviceKeyStorage {
    private let service: String

    public init(service: String) { self.service = service }

    private var query: [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: "device-key",
            kSecUseDataProtectionKeychain: true,
        ]
    }

    public func read() -> DeviceKeyRead {
        var found: CFTypeRef?
        switch SecItemCopyMatching(query.merging([kSecReturnData: true]) { $1 } as CFDictionary, &found) {
        case errSecSuccess:
            return (found as? Data).flatMap { try? P256.Signing.PrivateKey(rawRepresentation: $0) }.map(DeviceKeyRead.key) ?? .failed
        case errSecItemNotFound: return .none
        case errSecInteractionNotAllowed: return .locked
        default: return .failed
        }
    }

    public func save(_ key: P256.Signing.PrivateKey) -> Bool {
        SecItemAdd(query.merging([
            kSecValueData: key.rawRepresentation,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]) { $1 } as CFDictionary, nil) == errSecSuccess
    }
}
