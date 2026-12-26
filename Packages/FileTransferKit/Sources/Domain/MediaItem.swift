import Foundation

public nonisolated struct MediaItem: Identifiable {
    public let id = UUID()
    public let fileURL: URL
    /// Non-nil when this is a Live Photo still; points to the companion `.mov`.
    public let livePhotoVideoURL: URL?
    /// Base filename without extension, sourced from `NSItemProvider.suggestedName`.
    public let fileName: String?

    public init(fileURL: URL, livePhotoVideoURL: URL?, fileName: String?) {
        self.fileURL = fileURL
        self.livePhotoVideoURL = livePhotoVideoURL
        self.fileName = fileName
    }
}
