import Foundation

/// Port for adding and removing transfer history records.
/// Read access is intentionally excluded — the @Observable concrete store
/// is observed directly by Presentation for live UI updates.
protocol TransferHistoryGate {
    func add(_ record: TransferRecord)
    /// Removes the record with `id`, if there is one. Its cached attachments
    /// are the caller's to delete.
    func delete(_ id: UUID)
}
