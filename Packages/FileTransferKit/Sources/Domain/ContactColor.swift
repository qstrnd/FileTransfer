import Foundation

public nonisolated enum ContactColor: Int, Codable, CaseIterable, Sendable {
    case red = 0, purple, orange, yellow, tomato, skyBlue, blue, green

    // DJB2 over UTF-8 bytes — stable across devices and process restarts.
    public static func assigned(for name: String) -> ContactColor {
        let hash = name.utf8.reduce(5381) { ($0 &* 31) &+ $0 &+ Int($1) }
        return allCases[abs(hash) % allCases.count]
    }
}
