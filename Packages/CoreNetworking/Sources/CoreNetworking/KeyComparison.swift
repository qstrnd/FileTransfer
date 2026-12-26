import CryptoKit
import Foundation

/// Lets two people check that their devices are connected to each other and
/// not to someone in between, by comparing a six-digit code on both screens.
///
/// The code covers both devices' keys and a random number from each. The
/// asking device commits to its number before it hears the other's, so nobody
/// in between can search for keys that happen to give the same code: they get
/// one try in a million.
///
///     asking                      answering
///     commitment(to: a)  ──────►
///                        ◄──────  b
///     a                  ──────►  checks a against the commitment
///     code(…)                     code(…)
public nonisolated enum KeyComparison {
    public static let nonceLength = 32

    public static func makeNonce() -> Data {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    }

    /// What the asking device sends instead of its number.
    public static func commitment(to nonce: Data, askingKey: String) -> Data {
        Data(SHA256.hash(data: Data("commit".utf8) + nonce + Data(askingKey.utf8)))
    }

    public static func code(askingKey: String, answeringKey: String, askingNonce: Data, answeringNonce: Data) -> String {
        let hash = SHA256.hash(data: Data("code".utf8) + askingNonce + answeringNonce + Data(askingKey.utf8) + Data(answeringKey.utf8))
        let number = hash.prefix(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) } % 1_000_000
        return String(format: "%06llu", number)
    }
}
