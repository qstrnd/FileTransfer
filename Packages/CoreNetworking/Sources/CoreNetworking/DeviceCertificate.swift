import CryptoKit
import Foundation
import OSLog
import Security

/// This device's proof of identity: a private key that never leaves it, and a
/// self-signed certificate around the public half, because TLS wants one.
///
/// Nobody vouches for the certificate and nothing in it is trusted. What
/// counts is the key's fingerprint: a device seen before must prove the same
/// key again. The certificate is rebuilt from the key on every launch.
public nonisolated struct DeviceCertificate: @unchecked Sendable {
    public let identity: SecIdentity
    /// SHA-256 of the public key, in hex.
    public let fingerprint: String

    /// Nil only if Security refuses the key, which would be a bug here.
    public init?(key: P256.Signing.PrivateKey, name: String) {
        guard let der = try? Self.selfSigned(key, name: name),
              let certificate = SecCertificateCreateWithData(nil, der as CFData),
              let secKey = SecKeyCreateWithData(key.x963Representation as CFData, [
                  kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom,
                  kSecAttrKeyClass: kSecAttrKeyClassPrivate,
              ] as CFDictionary, nil),
              let identity = SecIdentityCreate(nil, certificate, secKey) else { return nil }
        self.identity = identity
        fingerprint = Self.fingerprint(publicKey: key.publicKey.x963Representation)
    }

    /// The fingerprint of the key a peer proved during a TLS handshake.
    public static func fingerprint(of trust: SecTrust) -> String? {
        guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate] else { return nil }
        return chain.first.flatMap(fingerprint(of:))
    }

    public static func fingerprint(of certificate: SecCertificate) -> String? {
        guard let key = SecCertificateCopyKey(certificate),
              let data = SecKeyCopyExternalRepresentation(key, nil) else { return nil }
        return fingerprint(publicKey: data as Data)
    }

    private static func fingerprint(publicKey: Data) -> String {
        SHA256.hash(data: publicKey).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - X.509

    /// The smallest certificate TLS accepts. Security can read certificates
    /// but has no way to make one.
    private static func selfSigned(_ key: P256.Signing.PrivateKey, name: String) throws -> Data {
        let ecdsaWithSHA256 = der(0x30, der(0x06, [0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x04, 0x03, 0x02]))
        let commonName = der(0x06, [0x55, 0x04, 0x03]) + der(0x0C, Array(name.utf8))
        let subject = der(0x30, der(0x31, der(0x30, commonName)))
        // Fixed dates: a wrong clock on either device must not matter.
        let validity = der(0x30, der(0x17, Array("250101000000Z".utf8)) + der(0x17, Array("491231235959Z".utf8)))
        let serial = der(0x02, [0x01] + (0..<8).map { _ in UInt8.random(in: 0...255) })
        let version3 = der(0xA0, der(0x02, [2]))
        let body = der(0x30, version3 + serial + ecdsaWithSHA256 + subject + validity + subject
            + Array(key.publicKey.derRepresentation))
        let signature = try key.signature(for: Data(body)).derRepresentation
        return Data(der(0x30, body + ecdsaWithSHA256 + der(0x03, [0] + Array(signature))))
    }

    /// One DER element: tag, length, contents.
    private static func der(_ tag: UInt8, _ contents: [UInt8]) -> [UInt8] {
        var length = [UInt8(truncatingIfNeeded: contents.count)]
        if contents.count >= 128 {
            var rest = contents.count
            length = []
            while rest > 0 { length.insert(UInt8(rest & 0xFF), at: 0); rest >>= 8 }
            length.insert(0x80 | UInt8(length.count), at: 0)
        }
        return [tag] + length + contents
    }
}

// MARK: - Keychain

extension DeviceCertificate {
    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Core", category: "Identity")

    /// This installation's certificate. The key is made on first use and kept
    /// in the Keychain under `service`, on this device only. `name` is the
    /// certificate's common name.
    public static func load(service: String, name: String) -> DeviceCertificate {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: "device-key",
            kSecUseDataProtectionKeychain: true,
        ]
        var found: CFTypeRef?
        let status = SecItemCopyMatching(query.merging([kSecReturnData: true]) { $1 } as CFDictionary, &found)
        if status == errSecSuccess, let data = found as? Data,
           let key = try? P256.Signing.PrivateKey(rawRepresentation: data), let saved = DeviceCertificate(key: key, name: name) {
            return saved
        }
        let key = P256.Signing.PrivateKey()
        // Only a missing key is replaced. An unreadable one (device not
        // unlocked since it started) is left alone: this launch runs on a
        // temporary key, and other devices will ask.
        if status == errSecItemNotFound {
            let added = SecItemAdd(query.merging([
                kSecValueData: key.rawRepresentation,
                kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            ]) { $1 } as CFDictionary, nil)
            if added != errSecSuccess { log.error("key not saved: \(added)") }
        } else {
            log.error("key not readable: \(status)")
        }
        return DeviceCertificate(key: key, name: name)!
    }
}
