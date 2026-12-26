import Foundation

public final class UserDefaultsRatingHistoryStore: RatingHistoryStore {
    private let defaults: UserDefaults
    private let key = "ft.ratingHistory"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var history: RatingHistory? {
        get { defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(RatingHistory.self, from: $0) } }
        set { defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: key) }
    }
}
