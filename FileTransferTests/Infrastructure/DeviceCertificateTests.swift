import CryptoKit
import Foundation
import Security
import Testing
@testable import FileTransfer

struct DeviceCertificateTests {
    @Test func aKeyAlwaysHasTheSameFingerprint() throws {
        let key = P256.Signing.PrivateKey()
        let first = try #require(DeviceCertificate(key: key)), second = try #require(DeviceCertificate(key: key))
        #expect(first.fingerprint == second.fingerprint && first.fingerprint.count == 64)
        let other = try #require(DeviceCertificate(key: P256.Signing.PrivateKey()))
        #expect(other.fingerprint != first.fingerprint)
    }

    @Test func theCertificateCarriesTheKeyAndSignsForItself() throws {
        let made = try #require(DeviceCertificate(key: P256.Signing.PrivateKey()))
        var certificate: SecCertificate?
        #expect(SecIdentityCopyCertificate(made.identity, &certificate) == errSecSuccess)
        let leaf = try #require(certificate)
        #expect(DeviceCertificate.fingerprint(of: leaf) == made.fingerprint)

        var trust: SecTrust?
        SecTrustCreateWithCertificates(leaf, SecPolicyCreateBasicX509(), &trust)
        let anchored = try #require(trust)
        SecTrustSetAnchorCertificates(anchored, [leaf] as CFArray)
        #expect(SecTrustEvaluateWithError(anchored, nil))
        #expect(DeviceCertificate.fingerprint(of: anchored) == made.fingerprint)
    }
}
