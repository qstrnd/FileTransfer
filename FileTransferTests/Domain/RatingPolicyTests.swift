@testable import CoreRating
@testable import FileTransfer
import Foundation
import Testing

struct RatingPolicyTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()
    /// Noon, so hours can be added without changing the day.
    private let start = Date(timeIntervalSince1970: 1_800_014_400)
    private func day(_ days: Int, hour: Int = 0) -> Date {
        start.addingTimeInterval(Double(days * 24 + hour) * 3600)
    }

    /// Successful transfers on the given days after the first use.
    private func history(successesOn days: [Int]) -> RatingHistory {
        var history = RatingHistory(firstUse: start)
        for day in days { history.recordSuccess(at: self.day(day), calendar: calendar) }
        return history
    }

    private func isDue(_ history: RatingHistory, on day: Int, version: String = "1.0") -> Bool {
        RatingPolicy.isDue(history, now: self.day(day, hour: 1), version: version, calendar: calendar)
    }

    @Test func asksAfterFiveSuccessesOnThreeDaysInTheSecondWeek() {
        #expect(isDue(history(successesOn: [0, 0, 3, 3, 7]), on: 7))
    }

    @Test func waitsForTheFifthSuccess() {
        #expect(!isDue(history(successesOn: [0, 3, 5, 7]), on: 7))
    }

    @Test func waitsForTheThirdDay() {
        #expect(!isDue(history(successesOn: [0, 0, 0, 0, 7, 7]), on: 7))
    }

    @Test func waitsAWeekFromTheFirstUse() {
        #expect(!isDue(history(successesOn: [0, 1, 2, 3, 4, 5]), on: 6))
    }

    @Test func neverOnADayWithAProblem() {
        var history = history(successesOn: [0, 1, 2, 3, 8])
        history.recordProblem(at: day(8))
        #expect(!isDue(history, on: 8))
        #expect(isDue(history, on: 9))
    }

    @Test func oncePerVersionAndEvery120Days() {
        var history = history(successesOn: [0, 1, 2, 3, 8])
        history.recordRequest(at: day(8), version: "1.0")
        #expect(!isDue(history, on: 400))
        #expect(!isDue(history, on: 100, version: "1.1"))
        #expect(isDue(history, on: 128, version: "1.1"))
    }
}
