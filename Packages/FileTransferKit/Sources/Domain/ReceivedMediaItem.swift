import Foundation

public nonisolated struct ReceivedMediaItem: Identifiable, Sendable {
    public let id = UUID()
    public let fileURL: URL
    public let isVideo: Bool
    /// Non-nil when this is a Live Photo still; points to the companion `.mov`.
    public let livePhotoVideoURL: URL?
    /// Resolved display filename including extension (e.g. "IMG_1234.heic" or
    /// "shared-photo-2026-06-28-abc123-1.heic"). Used when exporting to Files or Share.
    public let fileName: String?

    public init(fileURL: URL, isVideo: Bool, livePhotoVideoURL: URL?, fileName: String?) {
        self.fileURL = fileURL
        self.isVideo = isVideo
        self.livePhotoVideoURL = livePhotoVideoURL
        self.fileName = fileName
    }

    public var isLivePhoto: Bool { livePhotoVideoURL != nil }
}
