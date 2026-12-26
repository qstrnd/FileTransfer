import Domain
import Foundation

/// Decides whether a piece of text is a link: a single http or https URL and
/// nothing else.
///
/// Links travel as ordinary text messages, so an older app version shows them
/// as plain text. Only the receiving app decides to present one as a link.
/// Opening a URL from another device is a trust decision, so this accepts web
/// URLs only: never `file:`, `tel:`, custom app schemes or `javascript:`.
nonisolated enum SharedLink {
    /// Schemes a received link may open with.
    static let allowedSchemes: Set<String> = ["http", "https"]

    /// The URL `text` consists of, or nil when it holds anything else: words
    /// around the URL, several URLs, another scheme, or no host.
    static func url(in text: String?) -> URL? {
        guard let text else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              allowedSchemes.contains(scheme),
              let host = components.host, !host.isEmpty,
              let url = components.url
        else { return nil }
        return url
    }

    /// Whether `url` may be opened as a received link.
    static func isOpenable(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), allowedSchemes.contains(scheme),
              let host = url.host(), !host.isEmpty else { return false }
        return true
    }
}

nonisolated extension TransferMessage {
    /// The link this message consists of, if it is a single web URL.
    public nonisolated var link: URL? { SharedLink.url(in: text) }
}

nonisolated extension TransferRecord {
    /// The link a text transfer consists of, if it is a single web URL.
    public nonisolated var link: URL? {
        guard case .text = type else { return nil }
        return SharedLink.url(in: detail)
    }
}
