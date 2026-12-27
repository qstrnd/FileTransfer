import CryptoKit
import Foundation

/// What a device calls itself on the network: a random number, and a tag only
/// those who know the device's ID can recognise. To everyone else it's another
/// device each time it starts, so nobody can follow it around by this.
///
/// It proves nothing: anybody can repeat it. Who is really there shows when
/// connecting, by the key.
nonisolated struct DeviceAnnouncement: Hashable, Sendable {
    private static let length = 8

    private let number: Data
    private let tag: Data

    init(of deviceID: UUID) {
        number = Data((0..<Self.length).map { _ in UInt8.random(in: .min ... .max) })
        tag = Self.tag(for: deviceID, number)
    }

    /// Nil when it isn't one, e.g. an older version of the app.
    init?(instance: String) {
        let digits = instance.utf8.compactMap { Character(UnicodeScalar($0)).hexDigitValue.map(UInt8.init) }
        guard instance.utf8.count == Self.length * 4, digits.count == Self.length * 4 else { return nil }
        let bytes = stride(from: 0, to: digits.count, by: 2).map { digits[$0] << 4 | digits[$0 + 1] }
        number = Data(bytes.prefix(Self.length))
        tag = Data(bytes.suffix(Self.length))
    }

    /// The Bonjour service's name.
    var instance: String { (number + tag).map { String(format: "%02x", $0) }.joined() }

    func isFrom(_ deviceID: UUID) -> Bool { tag == Self.tag(for: deviceID, number) }

    /// Stands in for the ID of a device not met before, until it proves its own.
    var temporaryID: UUID {
        SHA256.hash(data: number + tag).withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
    }

    private static func tag(for deviceID: UUID, _ number: Data) -> Data {
        let key = withUnsafeBytes(of: deviceID.uuid) { SymmetricKey(data: Data($0)) }
        return Data(HMAC<SHA256>.authenticationCode(for: number, using: key).prefix(length))
    }
}
