import CryptoKit
import Domain
import Foundation

/// Proves on an unencrypted upload that the sender holds the receiver's token,
/// without showing the token to everyone on the network.
///
/// Covers everything the request says about the item, checksums and length
/// included. So what arrives can be read on the way, but not be changed or
/// come from someone else.
nonisolated enum UploadProof {
    /// What both sides make the key of. The receiver only keeps this of tokens
    /// from before it was restarted.
    static func digest(of token: String) -> String {
        SHA256.hash(data: Data(token.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func make(token: String, headers: [String: String], bytes: Int64) -> String {
        HMAC<SHA256>.authenticationCode(for: message(headers, bytes), using: key(digest(of: token)))
            .map { String(format: "%02x", $0) }.joined()
    }

    static func isRight(_ proof: String, tokenDigest: String, headers: [String: String], bytes: Int64) -> Bool {
        guard let code = decoded(hex: proof) else { return false }
        return HMAC<SHA256>.isValidAuthenticationCode(code, authenticating: message(headers, bytes), using: key(tokenDigest))
    }

    private static func decoded(hex text: String) -> Data? {
        let digits = Array(text.utf8)
        guard digits.count == 64 else { return nil }
        var data = Data()
        for start in stride(from: 0, to: digits.count, by: 2) {
            guard let byte = UInt8(String(decoding: digits[start..<start + 2], as: UTF8.self), radix: 16) else { return nil }
            data.append(byte)
        }
        return data
    }

    private static func key(_ digest: String) -> SymmetricKey { SymmetricKey(data: Data(digest.utf8)) }

    /// The size is left out of the headers: it's `bytes`, and only questions
    /// carry it.
    private static func message(_ headers: [String: String], _ bytes: Int64) -> Data {
        let left = [TransferHTTPHeaders.proof, TransferHTTPHeaders.size].map { $0.lowercased() }
        let lines = headers.map { ($0.key.lowercased(), $0.value) }
            .filter { $0.0.hasPrefix("x-ft-") && !left.contains($0.0) }
            .sorted { $0.0 < $1.0 }
            .map { "\($0.0):\($0.1)" }
        return Data((["\(bytes)"] + lines).joined(separator: "\n").utf8)
    }
}
