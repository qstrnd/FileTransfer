import UIKit
import UniformTypeIdentifiers

extension String {
    /// Stands for a folder where a file has its uppercased extension.
    nonisolated public static let folderFileType = "folder"
}

/// Colours of a file type, used by `DocumentCardView` (placeholder glyph and
/// wash) and `FileTypeLabel`. Takes an uppercased extension, or
/// `folderFileType`.
extension UIColor {
    /// The type's own colour, lighter in dark mode so it stays readable on a
    /// dark card.
    public static func fileTypeTint(for ext: String) -> UIColor {
        let base = fileTypeBase(for: ext)
        return UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? base.mixed(with: .white, by: 0.45)
                : base.mixed(with: .black, by: 0.12)
        }
    }

    /// Glass tint of the type's label: a pale wash of its colour, deep in dark
    /// mode. Dense enough to keep the text readable over any preview, while the
    /// preview still shows through.
    static func fileTypeGlass(for ext: String) -> UIColor {
        let base = fileTypeBase(for: ext)
        return UIColor { traits in
            let wash = traits.userInterfaceStyle == .dark
                ? base.mixed(with: .black, by: 0.72)
                : base.mixed(with: .white, by: 0.86)
            return wash.withAlphaComponent(0.82)
        }
    }

    /// Soft wash behind a file that has no preview, deeper in dark mode.
    public static func fileTypeWash(for ext: String) -> UIColor {
        let base = fileTypeBase(for: ext)
        return UIColor { traits in
            base.withAlphaComponent(traits.userInterfaceStyle == .dark ? 0.22 : 0.12)
        }
    }

    // MARK: - Base palette

    /// Mode-independent hues; the functions above derive both appearances.
    private static func fileTypeBase(for ext: String) -> UIColor {
        switch ext {
        case "PDF":          return UIColor(red: 0.86, green: 0.20, blue: 0.18, alpha: 1)
        case "DOC", "DOCX":  return UIColor(red: 0.17, green: 0.45, blue: 0.90, alpha: 1)
        case "XLS", "XLSX":  return UIColor(red: 0.13, green: 0.60, blue: 0.35, alpha: 1)
        case "PPT", "PPTX":  return UIColor(red: 0.91, green: 0.38, blue: 0.17, alpha: 1)
        case .folderFileType: return UIColor(red: 0.13, green: 0.55, blue: 0.92, alpha: 1)
        case "ZIP", "RAR":   return fileTypeArchive
        default:             return fileKindBase(for: ext)
        }
    }

    private static let fileTypeArchive = UIColor(red: 0.55, green: 0.40, blue: 0.80, alpha: 1)

    /// Colour by what the file is, for extensions without a brand colour.
    private static func fileKindBase(for ext: String) -> UIColor {
        let neutral = UIColor(red: 0.40, green: 0.40, blue: 0.44, alpha: 1)
        guard let type = UTType(filenameExtension: ext.lowercased()) else { return neutral }
        if type.conforms(to: .archive) { return fileTypeArchive }
        if type.conforms(to: .audio)   { return UIColor(red: 0.90, green: 0.30, blue: 0.50, alpha: 1) }
        if type.conforms(to: .movie)   { return UIColor(red: 0.35, green: 0.35, blue: 0.85, alpha: 1) }
        if type.conforms(to: .sourceCode) || type.conforms(to: .json) || type.conforms(to: .xml) {
            return UIColor(red: 0.10, green: 0.55, blue: 0.60, alpha: 1)
        }
        return neutral
    }

    private func mixed(with other: UIColor, by amount: CGFloat) -> UIColor {
        var (r1, g1, b1, a1): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        var (r2, g2, b2, a2): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        other.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        return UIColor(red: r1 + (r2 - r1) * amount, green: g1 + (g2 - g1) * amount,
                       blue: b1 + (b2 - b1) * amount, alpha: 1)
    }
}
