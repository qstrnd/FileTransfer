import Foundation

public nonisolated struct FileToSend: Sendable {
    public let url: URL
    public let name: String
    public let index: Int
    public let total: Int
    /// Packed into an archive on the way. `url` is the folder itself.
    public let isFolder: Bool

    public init(url: URL, name: String, index: Int, total: Int, isFolder: Bool = false) {
        self.url = url
        self.name = name
        self.index = index
        self.total = total
        self.isFolder = isFolder
    }
}
