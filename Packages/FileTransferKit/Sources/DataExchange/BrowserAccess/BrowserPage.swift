import Foundation

/// The web page's files, and its texts in the visitor's language.
nonisolated enum BrowserPage {
    static let script = load("js")
    static let style = load("css")
    private static let template = String(decoding: load("html"), as: UTF8.self)

    /// The page for a browser that asks for `acceptLanguage`. Anyone on the
    /// network can open it, so it doesn't say whose it is.
    static func html(acceptLanguage: String?) -> Data {
        struct Setup: Encodable {
            let strings: [String: String]
        }
        let language = language(for: acceptLanguage)
        let noScript = String(localized: "Turn on JavaScript to use this page.", bundle: bundle(for: language), locale: Locale(identifier: language))
        let setup = Setup(strings: strings(in: language))
        // "<" can't end the script element it's embedded in.
        let json = (try? JSONEncoder().encode(setup)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        return Data(template
            .replacingOccurrences(of: "{{lang}}", with: language)
            .replacingOccurrences(of: "{{dir}}", with: language == "ar" ? "rtl" : "ltr")
            .replacingOccurrences(of: "{{noscript}}", with: noScript)
            .replacingOccurrences(of: "{{setup}}", with: json.replacingOccurrences(of: "<", with: "\\u003c"))
            .utf8)
    }

    /// The app's best language for an Accept-Language header.
    static func language(for acceptLanguage: String?) -> String {
        let wanted = (acceptLanguage ?? "").split(separator: ",")
            .map { $0.split(separator: ";")[0].trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && $0 != "*" }
        let available = Bundle.main.localizations.filter { $0 != "Base" }
        return Bundle.preferredLocalizations(from: available, forPreferences: wanted.isEmpty ? ["en"] : wanted).first ?? "en"
    }

    private static func bundle(for language: String) -> Bundle {
        Bundle.main.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:)) ?? .main
    }

    private static func strings(in language: String) -> [String: String] {
        let bundle = bundle(for: language)
        func text(_ key: String.LocalizationValue) -> String {
            String(localized: key, bundle: bundle, locale: Locale(identifier: language))
        }
        // "{name}" is filled in by the page.
        return [
            "enterCode": text("Enter the code"),
            "codeHint": text("It’s on the screen of the device you want to connect to, next to the address."),
            "wrongCode": text("That code isn’t right. Check the screen of the other device."),
            "locked": text("Too many wrong codes. The code has changed. Try again in {time}."),
            "connected": text("Connected"),
            "sendFiles": text("Send files"),
            "sendFolder": text("Send a folder"),
            "asJPEG": text("Save photos as JPEG"),
            "text": text("Text"),
            "empty": text("Photos, files and text from {name} will appear here."),
            "network": text("Files go straight between your devices over Wi-Fi. Use a network you trust."),
            "received": text("Received"),
            "sent": text("Sent"),
            "download": text("Download"),
            "downloadAll": text("Download all"),
            "copy": text("Copy"),
            "copied": text("Copied to clipboard"),
            "away": text("{name} is away"),
            "awayUnnamed": text("The other device is away"),
            "awayHint": text("Ask them to open FileTransfer again. This page reconnects by itself."),
            "reconnecting": text("Trying to reconnect…"),
            "ended": text("Sharing has ended"),
            "endedHint": text("Files you downloaded are still on this device. To share again, scan a new code."),
            "drop": text("Drop files here to send"),
            "paste": text("Or paste with {keys}"),
            "send": text("Send"),
            "cancel": text("Cancel"),
            "close": text("Close"),
            "previous": text("Previous"),
            "next": text("Next"),
            "sending": text("Sending {name}"),
            "failed": text("{name} couldn’t be sent"),
            "tooLarge": text("There isn’t enough space on {name}."),
            "yourName": text("Your name"),
            "nameHint": text("This is how {name} sees you."),
            "save": text("Save"),
        ]
    }

    private static func load(_ type: String) -> Data {
        guard let url = Bundle.main.url(forResource: "BrowserPage", withExtension: type),
              let data = try? Data(contentsOf: url) else {
            assertionFailure("BrowserPage.\(type) is missing from the app")
            return Data()
        }
        return data
    }
}
