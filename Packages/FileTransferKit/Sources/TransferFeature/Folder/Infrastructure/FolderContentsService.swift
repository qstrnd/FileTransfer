import CoreUtilities
import Foundation

nonisolated struct FolderContentsService: FolderContentsGate {
    @concurrent
    func contents(of folder: URL) async -> [FolderItem] {
        Self.visible(in: folder).compactMap(Self.item).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    @concurrent
    func items(at urls: [URL]) async -> [FolderItem] { urls.compactMap(Self.item) }

    private static func item(at url: URL) -> FolderItem? {
        let name = url.lastPathComponent
        if url.isFolder { return FolderItem(url: url, name: name, content: .folder(itemCount: visible(in: url).count)) }
        return url.sizeOnDisk.map { FolderItem(url: url, name: name, content: .file(bytes: $0)) }
    }

    private static func visible(in folder: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey, .fileSizeKey], options: .skipsHiddenFiles)) ?? []
    }
}
