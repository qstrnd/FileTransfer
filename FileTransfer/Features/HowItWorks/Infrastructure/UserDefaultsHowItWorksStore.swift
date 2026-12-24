import Foundation

final class UserDefaultsHowItWorksStore: HowItWorksStore {
    private let defaults: UserDefaults
    private let key = "ft.hasSeenHowItWorks"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var hasSeenStory: Bool { defaults.bool(forKey: key) }
    func markStorySeen() { defaults.set(true, forKey: key) }
}
