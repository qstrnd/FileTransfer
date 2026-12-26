import Domain
import Foundation

/// What the received alert offers for the history: the setting for every
/// transfer, or leaving out just the one on screen.
nonisolated enum ReceivedHistoryChoice: Hashable, Sendable {
    case all(HistoryRetention)
    case notThisOne

    var title: String {
        switch self {
        case .all(let retention): retention.title
        case .notThisOne:
            String(localized: "Not This One", comment: "Choice under Keep in History: leaves out only the transfer just received")
        }
    }
}
