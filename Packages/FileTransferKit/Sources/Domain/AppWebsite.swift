import Foundation

/// The app's pages on the web, in the languages the app speaks.
public nonisolated enum AppWebsite: String, Sendable {
    /// Also linked in App Store Connect; Apple wants it in the app too.
    case privacyPolicy = "privacy/"
    /// How to write to the developer.
    case feedback = "#feedback"

    /// English is at the root, every other language in a folder of its own.
    /// - Parameter localization: The language the app is shown in ("pt-BR").
    public func url(localization: String? = Bundle.main.preferredLocalizations.first) -> URL {
        let language = localization?.lowercased() ?? "en"
        let folder = language == "en" || language == "base" ? "" : "\(language)/"
        return URL(string: "https://iakovlev.blog/filetransfer/\(folder)\(rawValue)")!
    }
}
