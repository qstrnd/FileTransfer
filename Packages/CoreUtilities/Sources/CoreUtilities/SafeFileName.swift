import Foundation

/// Sanitizes names and identifiers that arrive from peers before they touch
/// the filesystem. A peer controls file names, extensions and transfer IDs in
/// both transports; unsanitized, a name like `../Library/…` would escape the
/// intended directory when joined onto a path.
public nonisolated enum SafeFileName {
    public static let maxLength = 200

    /// A single path component safe to join onto a directory, or nil when
    /// nothing usable remains. Separators become "_", control characters are
    /// dropped, leading dots are removed (no hidden files, no "." or ".."),
    /// and the result is capped at `maxLength` characters, keeping the extension.
    public static func sanitize(_ raw: String) -> String? {
        var scalars = String.UnicodeScalarView()
        for scalar in raw.unicodeScalars {
            if CharacterSet.controlCharacters.contains(scalar) { continue }
            scalars.append(["/", "\\", ":"].contains(scalar) ? "_" : scalar)
        }
        var name = String(scalars).trimmingCharacters(in: .whitespacesAndNewlines)
        while name.hasPrefix(".") { name.removeFirst() }
        name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        guard name.count > maxLength else { return name }

        let ext = (name as NSString).pathExtension
        let keepExt = !ext.isEmpty && ext.count < 16
        let stemLimit = keepExt ? maxLength - ext.count - 1 : maxLength
        let stem = String((keepExt ? (name as NSString).deletingPathExtension : name).prefix(stemLimit))
        return keepExt ? "\(stem).\(ext)" : stem
    }

    /// Lowercased alphanumeric extension of at most 10 characters, else "bin".
    public static func sanitizeExtension(_ raw: String) -> String {
        let ext = raw.lowercased()
        guard (1...10).contains(ext.count),
              ext.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) && $0.isASCII })
        else { return "bin" }
        return ext
    }

    /// Transfer IDs are generated as hex/UUID text; anything else is rejected.
    public static func isSafeIdentifier(_ raw: String) -> Bool {
        (1...64).contains(raw.count)
            && raw.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "-") }
    }
}
