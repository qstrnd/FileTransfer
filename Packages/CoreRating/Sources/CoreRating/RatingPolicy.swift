import Foundation

/// What the app remembers to pick a good moment for the App Store rating
/// prompt. Only counts and dates, never what was sent or to whom.
public nonisolated struct RatingHistory: Codable, Equatable {
    public let firstUse: Date
    public private(set) var successes = 0
    /// Different days with a success.
    private(set) var successDays = 0
    private(set) var lastSuccess: Date?
    /// The last thing that failed or was cancelled.
    private(set) var lastProblem: Date?
    private(set) var lastRequest: Date?
    private(set) var lastRequestVersion: String?

    public init(firstUse: Date) { self.firstUse = firstUse }

    mutating func recordSuccess(at now: Date, calendar: Calendar) {
        successes += 1
        if lastSuccess.map({ !calendar.isDate($0, inSameDayAs: now) }) ?? true { successDays += 1 }
        lastSuccess = now
    }

    mutating func recordProblem(at now: Date) { lastProblem = now }

    mutating func recordRequest(at now: Date, version: String) {
        lastRequest = now
        lastRequestVersion = version
    }
}

/// When to ask for a rating: people who have used the app for a while, on a
/// day when everything worked, and rarely.
///
/// The app never asks first whether they like it: App Store guideline 5.6.1
/// forbids custom review prompts. iOS shows its own at most three times a year.
nonisolated enum RatingPolicy {
    static let minimumSuccesses = 5
    static let minimumSuccessDays = 3
    static let minimumDaysOfUse = 7
    static let minimumDaysBetweenRequests = 120

    static func isDue(_ history: RatingHistory, now: Date, version: String, calendar: Calendar) -> Bool {
        guard history.successes >= minimumSuccesses,
              history.successDays >= minimumSuccessDays,
              hasPassed(minimumDaysOfUse, since: history.firstUse, now: now),
              history.lastRequestVersion != version else { return false }
        if let problem = history.lastProblem, calendar.isDate(problem, inSameDayAs: now) { return false }
        if let request = history.lastRequest {
            return hasPassed(minimumDaysBetweenRequests, since: request, now: now)
        }
        return true
    }

    private static func hasPassed(_ days: Int, since date: Date, now: Date) -> Bool {
        now.timeIntervalSince(date) >= Double(days) * 24 * 60 * 60
    }
}
