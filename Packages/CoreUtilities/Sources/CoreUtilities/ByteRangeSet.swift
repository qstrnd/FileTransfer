import Foundation

/// Which bytes of a file are there. Ranges are kept sorted, apart from each
/// other, and don't include their end.
public nonisolated struct ByteRangeSet: Codable, Sendable, Equatable {
    public private(set) var ranges: [Range<Int64>] = []

    public init(_ ranges: [Range<Int64>] = []) {
        for range in ranges { insert(range) }
    }

    public var count: Int64 { ranges.reduce(0) { $0 + Int64($1.count) } }

    public mutating func insert(_ new: Range<Int64>) {
        guard !new.isEmpty else { return }
        var merged = new
        var result: [Range<Int64>] = []
        for range in ranges {
            // Ranges that touch become one.
            if range.upperBound < merged.lowerBound || range.lowerBound > merged.upperBound {
                result.append(range)
            } else {
                merged = min(range.lowerBound, merged.lowerBound)..<max(range.upperBound, merged.upperBound)
            }
        }
        result.append(merged)
        ranges = result.sorted { $0.lowerBound < $1.lowerBound }
    }

    public mutating func remove(_ gone: Range<Int64>) {
        guard !gone.isEmpty else { return }
        ranges = ranges.flatMap { range -> [Range<Int64>] in
            guard range.overlaps(gone) else { return [range] }
            var left: [Range<Int64>] = []
            if range.lowerBound < gone.lowerBound { left.append(range.lowerBound..<gone.lowerBound) }
            if gone.upperBound < range.upperBound { left.append(gone.upperBound..<range.upperBound) }
            return left
        }
    }

    /// What isn't there yet of a file of `size` bytes.
    public func missing(of size: Int64) -> ByteRangeSet {
        var rest = ByteRangeSet([0..<max(0, size)])
        for range in ranges { rest.remove(range) }
        return rest
    }

    /// The ranges cut into pieces of at most `length` bytes.
    public func pieces(of length: Int64) -> [Range<Int64>] {
        ranges.flatMap { range in
            stride(from: range.lowerBound, to: range.upperBound, by: Int64.Stride(length)).map {
                // Not `$0 + length`, which can be more than fits.
                $0..<($0 + min(length, range.upperBound - $0))
            }
        }
    }

    // MARK: - Text

    /// "0-100,250-300", for a header.
    public var text: String { ranges.map { "\($0.lowerBound)-\($0.upperBound)" }.joined(separator: ",") }

    /// More gaps than a file gets by breaking off now and then.
    static let maxRangesInText = 1_000

    /// Nil for anything but what `text` produces for a file of `size` bytes:
    /// the text comes from another device.
    public init?(text: String, size: Int64) {
        self.init()
        guard !text.isEmpty else { return }
        let parts = text.split(separator: ",", maxSplits: Self.maxRangesInText, omittingEmptySubsequences: false)
        guard parts.count <= Self.maxRangesInText else { return nil }
        for part in parts {
            guard let range = Self.range(part), range.upperBound <= size else { return nil }
            insert(range)
        }
    }

    public static func range(_ text: some StringProtocol) -> Range<Int64>? {
        let ends = text.split(separator: "-", omittingEmptySubsequences: false).map { Int64($0) }
        guard ends.count == 2, let start = ends[0], let end = ends[1], start >= 0, start < end else { return nil }
        return start..<end
    }
}
