import Foundation

/// Files that arrived but never got anywhere, because the app ended before
/// they were handed over.
public nonisolated enum LeftoverFiles {
    static let fromDevice = "http_recv_"
    static let fromBrowser = "browser_"
    /// Folders packed to be sent.
    static let packed = "packed_"
    /// The last is from earlier versions.
    private static let prefixes = [fromDevice, fromBrowser, packed, "peer_recv_"]

    /// Only before anything can arrive: it can't tell new ones from old ones.
    public static func remove(from folder: URL = FileManager.default.temporaryDirectory) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in names where prefixes.contains(where: name.hasPrefix) {
            try? FileManager.default.removeItem(at: folder.appending(path: name))
        }
        // The random ID of earlier versions. Devices are known by their key now.
        UserDefaults.standard.removeObject(forKey: "ft.deviceIdentity.uuid")
    }
}
