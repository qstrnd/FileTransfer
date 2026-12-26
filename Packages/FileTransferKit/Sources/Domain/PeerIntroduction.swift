import Foundation

/// How a device introduces itself on a connection. Who it is, it proves with
/// its key.
public nonisolated struct PeerIntroduction: Codable, Equatable, Sendable {
    /// Counts up when something changes that `abilities` can't express.
    public static let currentVersion = 2

    public let name: String
    public let version: Int
    /// `PeerAbility`s, and those of later versions.
    private let abilities: [String]

    public init(name: String, version: Int = currentVersion, abilities: [PeerAbility] = PeerAbility.allCases) {
        self.name = PeerMessage.cleanName(name)
        self.version = version
        self.abilities = abilities.map(\.rawValue)
    }

    public func has(_ ability: PeerAbility) -> Bool { abilities.contains(ability.rawValue) }
}

/// What not every version can do. A device only uses what the other one has.
public nonisolated enum PeerAbility: String, CaseIterable, Sendable {
    /// Takes a file first and its checksum later.
    case lateChecksum
    /// Goes on with a file sent over the connection where it broke off.
    case continuedFiles
}
