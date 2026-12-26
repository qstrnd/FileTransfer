import Foundation

public nonisolated struct FileToSend: Sendable {
    public let url: URL
    public let name: String
    public let index: Int
    public let total: Int

    public init(url: URL, name: String, index: Int, total: Int) {
        self.url = url
        self.name = name
        self.index = index
        self.total = total
    }
}
