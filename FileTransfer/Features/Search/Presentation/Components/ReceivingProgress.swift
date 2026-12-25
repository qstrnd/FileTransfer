import Foundation

/// Generic progress snapshot shared by the receiving toast for both media and file transfers.
struct ReceivingProgress: Equatable {
    let id: String
    let senderName: String
    let receivedCount: Int
    let totalCount: Int
    /// How much has arrived in whole percent, when it's known.
    var percent: Int?
}

extension [ReceivingProgress] {
    /// Everything that's arriving as one, nil when nothing is.
    var combined: ReceivingProgress? {
        guard count > 1, let first else { return first }
        var names: [String] = []
        for name in map(\.senderName) where !names.contains(name) { names.append(name) }
        return ReceivingProgress(
            id: first.id, senderName: names.joined(separator: ", "),
            receivedCount: map(\.receivedCount).reduce(0, +), totalCount: map(\.totalCount).reduce(0, +))
    }
}

extension IncomingMediaTransfer {
    var receivingProgress: ReceivingProgress {
        ReceivingProgress(id: id, senderName: senderName, receivedCount: receivedCount, totalCount: totalCount)
    }
}

extension IncomingFileTransfer {
    var receivingProgress: ReceivingProgress {
        ReceivingProgress(id: id, senderName: senderName, receivedCount: receivedCount, totalCount: totalCount)
    }
}
