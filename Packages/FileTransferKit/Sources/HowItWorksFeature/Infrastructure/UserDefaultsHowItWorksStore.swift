import Foundation

public final class UserDefaultsHowItWorksStore: HowItWorksStore {
    private let defaults: UserDefaults
    private let key = "ft.hasSeenHowItWorks"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var hasSeenStory: Bool { defaults.bool(forKey: key) }
    public func markStorySeen() { defaults.set(true, forKey: key) }
}
