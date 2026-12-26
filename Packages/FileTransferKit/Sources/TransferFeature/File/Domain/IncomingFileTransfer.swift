import Domain
import Foundation

nonisolated struct IncomingFileTransfer: Identifiable {
    let id: String
    let senderName: String
    var senderID: Peer.ID? = nil
    let totalCount: Int
    private(set) var received: [Int: ReceivedFile] = [:]

    var receivedCount: Int { received.count }
    var isComplete: Bool { received.count >= totalCount }
    /// Every file received so far.
    var receivedURLs: [URL] { received.values.map(\.url) }

    mutating func add(_ file: ReceivedFile, at index: Int) {
        received[index] = file
    }

    var orderedFiles: [ReceivedFile] {
        (0..<totalCount).compactMap { received[$0] }
    }
}
