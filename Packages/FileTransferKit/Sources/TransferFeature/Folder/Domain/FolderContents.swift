import Foundation

/// Something in a folder, as a list shows it.
nonisolated struct FolderItem: Identifiable, Equatable, Sendable {
    enum Content: Equatable, Sendable {
        case file(bytes: Int64)
        case folder(itemCount: Int)
    }

    let url: URL
    let name: String
    let content: Content

    var id: URL { url }
    var isFolder: Bool { if case .folder = content { true } else { false } }
}

/// Reads what's in a received or sent folder.
nonisolated protocol FolderContentsGate: Sendable {
    /// By name, without hidden files. Empty when the folder is gone.
    func contents(of folder: URL) async -> [FolderItem]
    /// The same for files and folders that aren't in one place, in their order.
    func items(at urls: [URL]) async -> [FolderItem]
}
