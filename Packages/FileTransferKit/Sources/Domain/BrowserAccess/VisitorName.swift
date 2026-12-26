import CoreUtilities
import Foundation

/// The name a visitor starts with. A browser never tells what its device is
/// called, but the local network often knows ("Annas-iPhone.fritz.box").
public nonisolated enum VisitorName {
    public static let maxLength = 24

    /// The network's name for the device, else what kind of device it is.
    /// Nil when neither says anything.
    public static func proposed(networkName: String?, browser: BrowserDescription) -> String? {
        networkName.flatMap(readable) ?? kind(of: browser)
    }

    /// "Annas-iPhone.fritz.box" → "Annas iPhone". Nil for names a machine made
    /// up, which say less than the kind of device.
    static func readable(_ networkName: String) -> String? {
        guard let label = networkName.split(separator: ".").first.map(String.init),
              let safe = SafeFileName.sanitize(label), !safe.lowercased().hasPrefix("xn--") else { return nil }
        let words = safe.split { "-_ ".contains($0) }.map(String.init)
        guard words.contains(where: { $0.contains(where: \.isLetter) }),
              !words.contains(where: isCode),
              // An address in disguise: "192-168-1-5", "dhcp-1-5".
              words.filter({ $0.allSatisfy(\.isNumber) }).count < 2 else { return nil }
        let meaningless = ["localhost", "unknown", "android", "client", "host", "dhcp", "ip"]
        guard !meaningless.contains(words[0].lowercased()) || words.count > 2 else { return nil }
        // "DESKTOP-4F7K2" is how Windows writes it.
        let name = safe.contains(where: \.isLowercase) ? words.joined(separator: " ") : safe
        return String(name.prefix(maxLength)).trimmingCharacters(in: .whitespaces)
    }

    /// Part of a hardware address or a random ID.
    private static func isCode(_ word: String) -> Bool {
        word.count >= 8 && word.allSatisfy(\.isHexDigit) && word.contains(where: \.isNumber)
    }

    /// Product names, the same in every language.
    private static func kind(of browser: BrowserDescription) -> String? {
        switch browser.system {
        case "Windows": "Windows PC"
        case "Linux": "Linux PC"
        case "ChromeOS": "Chromebook"
        default: browser.system
        }
    }
}

/// Asks the local network what a device is called.
public nonisolated protocol DeviceNameGate: Sendable {
    /// Nil when nobody knows, or doesn't answer soon.
    func name(ofDeviceAt address: String) async -> String?
}
