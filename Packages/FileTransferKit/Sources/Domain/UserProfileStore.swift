import Foundation

/// The user's chosen display identity — persisted after the first onboarding completion.
public nonisolated struct UserProfile: Codable, Equatable, Sendable {
    public let emoji: String
    public let name: String

    public init(emoji: String, name: String) {
        self.emoji = emoji
        self.name = name
    }
}

/// Read/write access to the saved user profile.
public protocol UserProfileStore {
    /// Returns the saved profile, or nil if onboarding has never been completed.
    var savedProfile: UserProfile? { get }
    func save(_ profile: UserProfile)
}
