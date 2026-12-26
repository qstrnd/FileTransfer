import Foundation

public nonisolated struct TransferMessage: Sendable, Identifiable, Equatable {
    public let id: UUID
    public let senderName: String
    public let text: String

    public nonisolated init(senderName: String, text: String) {
        self.id = UUID()
        self.senderName = senderName
        self.text = text
    }
}
