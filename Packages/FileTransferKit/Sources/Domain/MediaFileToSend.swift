import Foundation

/// A single file entry in a batch media transfer, carrying the metadata
/// needed to encode the wire-format resource name.
public nonisolated struct MediaFileToSend: Sendable {
    public let url: URL
    /// Position of the user-visible item this file belongs to (0-based).
    public let logicalIndex: Int
    /// Number of user-visible items in this transfer (not file count).
    public let logicalTotal: Int
    public let kind: MediaFileKind
    /// Base filename without extension (e.g. "IMG_1234"). Nil for LP companion videos.
    public let suggestedName: String?

    public init(
        url: URL,
        logicalIndex: Int,
        logicalTotal: Int,
        kind: MediaFileKind,
        suggestedName: String?
    ) {
        self.url = url
        self.logicalIndex = logicalIndex
        self.logicalTotal = logicalTotal
        self.kind = kind
        self.suggestedName = suggestedName
    }
}

public nonisolated enum MediaFileKind: String, Codable, Sendable {
    case regular
    case livePhotoStill = "lp"
    case livePhotoVideo = "lpv"
}
