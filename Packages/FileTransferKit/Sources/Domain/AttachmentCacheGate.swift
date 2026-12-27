import Foundation

/// Port for caching transfer-attachment files in a persistent local store.
/// Domain returns plain URLs and byte counts; Infrastructure owns the file operations.
public protocol AttachmentCacheGate: Sendable {
    /// Copies `urls` into a per-record subdirectory and returns the new persistent URLs.
    /// `names[i]` is the desired filename for `urls[i]`; pass `nil` to let the cache
    /// generate a simple fallback name (e.g. "image.png", "document1.pdf").
    func cache(_ urls: [URL], names: [String?], forRecord id: UUID) async -> [URL]
    /// Sums the on-disk byte sizes of the given files, and of everything in the
    /// folders among them. That takes a while for a large folder.
    func fileBytes(for urls: [URL]) async -> Int64
    /// Removes all cached files for a record.
    func delete(recordID id: UUID)
    /// Deletes per-record attachment folders created before `cutoff` (judged by
    /// the folder's filesystem creation date) and returns the record IDs removed.
    func pruneAttachments(olderThan cutoff: Date) async -> [UUID]
}

extension AttachmentCacheGate {
    public func pruneAttachments(olderThan cutoff: Date) async -> [UUID] { [] }
}
