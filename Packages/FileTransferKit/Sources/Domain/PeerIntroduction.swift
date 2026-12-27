import Foundation

/// How a device introduces itself on a connection. Who it is, it proves with
/// its key.
public nonisolated struct PeerIntroduction: Codable, Equatable, Sendable {
    /// Counts up when something changes that `abilities` can't express.
    public static let currentVersion = 2
    /// The oldest version this app still talks to. When to raise which:
    /// docs/protocol-versions.md.
    public static let oldestSupportedVersion = 2

    public let name: String
    public let version: Int
    /// The oldest version the device still talks to. Nil from apps that don't
    /// say: they talk to all.
    public let minimumVersion: Int?
    /// `PeerAbility`s, and those of later versions.
    private let abilities: [String]

    public init(name: String, version: Int = currentVersion, minimumVersion: Int? = oldestSupportedVersion, abilities: [PeerAbility] = PeerAbility.allCases) {
        self.name = PeerMessage.cleanName(name)
        self.version = version
        self.minimumVersion = minimumVersion
        self.abilities = abilities.map(\.rawValue)
    }

    public func has(_ ability: PeerAbility) -> Bool { abilities.contains(ability.rawValue) }

    /// Whether this device and one that introduces itself as `other` can talk.
    /// Both work it out from the same two introductions, so they agree.
    public func compatibility(with other: PeerIntroduction) -> PeerCompatibility {
        if let minimum = other.minimumVersion, version < minimum { return .needsUpdateHere }
        if let minimumVersion, other.version < minimumVersion { return .needsUpdateThere }
        return .compatible
    }
}

public nonisolated enum PeerCompatibility: Sendable {
    case compatible
    /// This device's app is too old for the other one.
    case needsUpdateHere
    /// The other device's app is too old for this one.
    case needsUpdateThere
}

/// What not every version can do. A device only uses what the other one has.
public nonisolated enum PeerAbility: String, CaseIterable, Sendable {
    /// Takes a file first and its checksum later.
    case lateChecksum
}
