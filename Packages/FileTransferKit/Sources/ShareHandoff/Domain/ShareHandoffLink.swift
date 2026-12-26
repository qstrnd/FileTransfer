import Foundation

/// Names both targets must agree on: the App Group, and the URL the extension
/// opens the app with (`filetransfer://share?id=<UUID>`).
public nonisolated enum ShareHandoffLink {
    public static let appGroupIdentifier = "group.com.qstrnd.FileTransfer"
    public static let scheme = "filetransfer"
    public static let host = "share"

    public static func url(for id: UUID) -> URL {
        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        components.queryItems = [URLQueryItem(name: "id", value: id.uuidString)]
        return components.url!
    }

    /// True for any share link, even one whose id is missing or malformed:
    /// the app looks in the inbox either way.
    public static func isShareLink(_ url: URL) -> Bool {
        url.scheme?.lowercased() == scheme && url.host?.lowercased() == host
    }

    static func handoffID(from url: URL) -> UUID? {
        guard isShareLink(url),
              let value = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "id" })?.value
        else { return nil }
        return UUID(uuidString: value)
    }
}
