import Foundation

extension UUID {
    /// The ID of the device that holds the key with this fingerprint. Whoever
    /// proves the key has the ID, and nobody else can.
    /// - Parameter fingerprint: SHA-256 of the public key, in hex.
    public nonisolated init?(deviceKey fingerprint: String) {
        let digits = fingerprint.utf8.prefix(32).compactMap { Character(UnicodeScalar($0)).hexDigitValue.map(UInt8.init) }
        guard fingerprint.utf8.count == 64, digits.count == 32 else { return nil }
        let bytes = stride(from: 0, to: 32, by: 2).map { digits[$0] << 4 | digits[$0 + 1] }
        self = bytes.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
    }
}
