import Foundation

/// The part of a file asked for by an HTTP `Range` header. Browsers use it to
/// resume downloads. Only a single range is supported; anything else gets the
/// whole file, which the standard allows.
public nonisolated enum ByteRange {
    public enum Answer: Equatable, Sendable {
        case whole
        case part(Range<Int64>)
        case unsatisfiable
    }

    public static func parse(_ header: String?, size: Int64) -> Answer {
        guard let header, header.hasPrefix("bytes="), !header.contains(",") else { return .whole }
        let bounds = header.dropFirst("bytes=".count).split(separator: "-", omittingEmptySubsequences: false)
        guard bounds.count == 2 else { return .whole }
        switch (Int64(bounds[0]), Int64(bounds[1])) {
        case (let start?, let end?):
            guard start <= end else { return .whole }
            return start < size ? .part(start..<min(end, size - 1) + 1) : .unsatisfiable
        case (let start?, nil) where bounds[1].isEmpty:
            return start < size ? .part(start..<size) : .unsatisfiable
        case (nil, let count?) where bounds[0].isEmpty:
            return count > 0 && size > 0 ? .part(max(0, size - count)..<size) : .unsatisfiable
        default:
            return .whole
        }
    }
}
