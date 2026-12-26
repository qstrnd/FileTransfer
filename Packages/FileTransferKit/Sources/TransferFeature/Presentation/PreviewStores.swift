#if DEBUG
import Domain
import Foundation
import Observation

/// Histories for previews: in memory, gone with the preview.
@Observable
final class PreviewHistoryStore: TransferHistoryStoring {
    private(set) var records: [TransferRecord] = []
    var isRecordingEnabled = true
    func add(_ record: TransferRecord) { records.insert(record, at: 0) }
    func delete(_ id: UUID) { records.removeAll { $0.id == id } }
    func deleteAll(except kept: Set<UUID>) -> [UUID] { [] }
    func prune(before cutoff: Date) -> [UUID] { [] }
}

final class PreviewConnectionHistory: ConnectionHistoryStore {
    func hasConnected(to deviceID: UUID) -> Bool { false }
    func record(_ record: ConnectionRecord) {}
    func allRecords() -> [ConnectionRecord] { [] }
    func remove(_ deviceID: UUID) {}
}

final class PreviewAttachmentCache: AttachmentCacheGate {
    func cache(_ urls: [URL], names: [String?], forRecord id: UUID) async -> [URL] { urls }
    func fileBytes(for urls: [URL]) -> Int64 { 0 }
    func delete(recordID id: UUID) {}
}
#endif
