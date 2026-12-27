import CryptoKit
import Foundation
import OSLog
import Security

/// Where the private key is kept.
public nonisolated protocol DeviceKeyStorage: Sendable {
    func read() -> DeviceKeyRead
    /// Makes a key in the Secure Enclave, where even this app can't read it.
    /// Nil when there's none to make it in.
    func makeInEnclave() -> SecKey?
    /// False when it couldn't be kept.
    func save(_ key: P256.Signing.PrivateKey) -> Bool
}

public nonisolated enum DeviceKeyRead: @unchecked Sendable {
    case key(P256.Signing.PrivateKey)
    case enclaveKey(SecKey)
    case none
    /// It's there, but can't be read until the device is unlocked for the
    /// first time since it started.
    case locked
    case failed(OSStatus)
}

/// This installation's certificate. Its key is made on first use and kept, on
/// this device only.
public nonisolated final class DeviceCertificateStore: @unchecked Sendable {
    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Core", category: "Identity")

    private let storage: any DeviceKeyStorage
    private let name: String
    private let lock = NSLock()
    /// Made, but not kept yet.
    private var unsaved: P256.Signing.PrivateKey?
    private var made: DeviceCertificate?

    /// - Parameter name: the certificate's common name.
    public init(storage: any DeviceKeyStorage, name: String) { (self.storage, self.name) = (storage, name) }

    /// Nil while the device wasn't unlocked since it started. Ask again later:
    /// with a key made up for the meantime, this would be another device.
    public var certificate: DeviceCertificate? {
        lock.withLock {
            if let made {
                if let unsaved { save(unsaved) }
                return made
            }
            switch storage.read() {
            case .key(let key): made = DeviceCertificate(key: key, name: name)
            case .enclaveKey(let key): made = DeviceCertificate(key: key, name: name)
            case .locked: return nil
            case .none:
                made = storage.makeInEnclave().flatMap { DeviceCertificate(key: $0, name: name) }
                if made == nil {
                    let key = P256.Signing.PrivateKey()
                    save(key)
                    made = DeviceCertificate(key: key, name: name)
                }
            case .failed(let status):
                // It won't get better by waiting. Other devices will ask.
                Self.log.error("key not readable (\(status)), using a temporary one")
                made = DeviceCertificate(key: P256.Signing.PrivateKey(), name: name)
            }
            return made
        }
    }

    /// Tried again each time it's needed, so the next launch has the same one.
    private func save(_ new: P256.Signing.PrivateKey) {
        unsaved = storage.save(new) ? nil : new
        if unsaved != nil { Self.log.error("key not saved") }
    }
}

/// Keeps the key in the Secure Enclave, and where there's none (or for an
/// installation that has one already) in the Keychain, under `service`.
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
            return (found as? Data).flatMap { try? P256.Signing.PrivateKey(rawRepresentation: $0) }.map(DeviceKeyRead.key) ?? .failed(errSecDecode)
        case errSecItemNotFound: return readInEnclave()
        case errSecInteractionNotAllowed: return .locked
        case let status: return .failed(status)
        }
    }

    private var tag: Data { Data(service.utf8) }

    private func readInEnclave() -> DeviceKeyRead {
        var found: CFTypeRef?
        let status = SecItemCopyMatching([
            kSecClass: kSecClassKey,
            kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrApplicationTag: tag,
            kSecUseDataProtectionKeychain: true,
            kSecReturnRef: true,
        ] as CFDictionary, &found)
        switch status {
        case errSecSuccess: return found.map { .enclaveKey($0 as! SecKey) } ?? .failed(errSecDecode)
        case errSecItemNotFound: return .none
        case errSecInteractionNotAllowed: return .locked
        case let status: return .failed(status)
        }
    }

    public func makeInEnclave() -> SecKey? {
        guard SecureEnclave.isAvailable, let access = SecAccessControlCreateWithFlags(
            nil, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly, .privateKeyUsage, nil) else { return nil }
        return SecKeyCreateRandomKey([
            kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeySizeInBits: 256,
            kSecAttrTokenID: kSecAttrTokenIDSecureEnclave,
            kSecUseDataProtectionKeychain: true,
            kSecPrivateKeyAttrs: [
                kSecAttrIsPermanent: true, kSecAttrApplicationTag: tag, kSecAttrAccessControl: access,
            ] as [CFString: Any],
        ] as CFDictionary, nil)
    }

    /// For tests.
    func remove() {
        SecItemDelete(query as CFDictionary)
        SecItemDelete([kSecClass: kSecClassKey, kSecAttrApplicationTag: tag, kSecUseDataProtectionKeychain: true] as CFDictionary)
    }

    public func save(_ key: P256.Signing.PrivateKey) -> Bool {
        SecItemAdd(query.merging([
            kSecValueData: key.rawRepresentation,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]) { $1 } as CFDictionary, nil) == errSecSuccess
    }
}
