@testable import CoreNetworking
@testable import DataExchange
import CryptoKit
import Foundation
import Network
import Security
import Testing

/// Whether a key that never leaves the Secure Enclave works for everything
/// this app does with one.
@MainActor struct EnclaveKeyTests {
    @Test func works() async throws {
        #expect(SecureEnclave.isAvailable)
        var error: Unmanaged<CFError>?
        let key = SecKeyCreateRandomKey([
            kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom, kSecAttrKeySizeInBits: 256,
            kSecAttrTokenID: kSecAttrTokenIDSecureEnclave,
            kSecPrivateKeyAttrs: [kSecAttrAccessControl: SecAccessControlCreateWithFlags(
                nil, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly, .privateKeyUsage, nil)!],
        ] as CFDictionary, &error)
        let made = try #require(key, "\(String(describing: error?.takeRetainedValue()))")
        let certificate = try #require(DeviceCertificate(key: made, name: "Test"))
        let listener = try NWListener(using: HTTPFileTransferServer.parameters(certificate))
        listener.newConnectionHandler = { $0.start(queue: .main) }
        listener.start(queue: .main)
        for _ in 0..<200 where listener.port == nil || listener.port == 0 { try await Task.sleep(for: .milliseconds(20)) }
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, _, done in done(true) }, .main)
        let connection = NWConnection(host: "127.0.0.1", port: try #require(listener.port), using: NWParameters(tls: tls))
        connection.start(queue: .main)
        for _ in 0..<200 where connection.state != .ready { try await Task.sleep(for: .milliseconds(20)) }
        #expect(connection.state == .ready)
    }
}
