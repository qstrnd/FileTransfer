import UIKit
import DeviceKit

struct DeviceInfo {
    struct Identity {
        let emoji: String
        let name: String
    }

    static func current() -> Identity {
        #if targetEnvironment(macCatalyst)
        // Mac Catalyst reports the generic "iPad" from UIDevice.current.name,
        // so derive the Mac's own name from its local host name instead.
        return Identity(emoji: "💻", name: macName(fromHostName: ProcessInfo.processInfo.hostName))
        #else
        // As of iOS 16, UIDevice.current.name returns a generic string like "iPhone"
        // without additional entitlements, so we propose the hardware model name instead.
        let emoji = UIDevice.current.userInterfaceIdiom == .pad ? "📱" : "📱"
        return Identity(emoji: emoji, name: Device.current.safeDescription)
        #endif
    }

    /// Turns a Bonjour host name into a readable computer name:
    /// "andys-macbook-pro.local" → "Andys MacBook Pro". Words typed in lower
    /// case are capitalized (Apple product names get their own spelling);
    /// anything with capitals is kept as is. Falls back to "Mac" for empty,
    /// numeric or "localhost" names.
    nonisolated static func macName(fromHostName hostName: String) -> String {
        var name = hostName
        if let dot = name.firstIndex(of: ".") { name = String(name[..<dot]) }
        let words = name.split(whereSeparator: { $0 == "-" || $0 == " " }).map { word -> String in
            let text = String(word)
            guard text == text.lowercased() else { return text }
            return productSpellings[text] ?? text.prefix(1).uppercased() + text.dropFirst()
        }
        let result = words.joined(separator: " ")
        let isUsable = !result.isEmpty
            && result.lowercased() != "localhost"
            && result.contains(where: \.isLetter)
        return isUsable ? result : "Mac"
    }

    nonisolated private static let productSpellings: [String: String] = [
        "mac": "Mac", "macbook": "MacBook", "imac": "iMac", "macmini": "Mac mini",
        "mini": "mini", "pro": "Pro", "air": "Air", "studio": "Studio",
    ]
}
