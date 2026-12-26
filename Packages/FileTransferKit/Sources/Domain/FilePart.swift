import CoreUtilities
import Foundation

/// A piece of a file sent on its own, after an upload was cut off.
public nonisolated struct FilePart: Sendable, Equatable {
    /// Losing one costs little to send again, and a few of them queued up keep
    /// a fast network busy.
    public static let length: Int64 = 32 << 20

    public let range: Range<Int64>
    /// Size of the whole file.
    public let size: Int64
    /// Of this piece alone, so a damaged one is sent again alone.
    public let sha256Hex: String

    /// "start-end/size", for a header. The end isn't included.
    public var text: String { "\(range.lowerBound)-\(range.upperBound)/\(size)" }

    public init(range: Range<Int64>, size: Int64, sha256Hex: String) {
        self.range = range
        self.size = size
        self.sha256Hex = sha256Hex
    }

    public init?(text: String, sha256Hex: String) {
        let halves = text.split(separator: "/", omittingEmptySubsequences: false)
        guard halves.count == 2, let range = ByteRangeSet.range(halves[0]), let size = Int64(halves[1]),
              range.upperBound <= size, sha256Hex.count == 64 else { return nil }
        self.init(range: range, size: size, sha256Hex: sha256Hex.lowercased())
    }
}
