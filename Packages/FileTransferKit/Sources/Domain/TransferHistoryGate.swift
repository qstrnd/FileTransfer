import Foundation

/// Port for adding and removing transfer history records.
public protocol TransferHistoryGate {
    func add(_ record: TransferRecord)
    /// Removes the record with `id`, if there is one. Its cached attachments
    /// are the caller's to delete.
    func delete(_ id: UUID)
}

/// The whole history, for the screens that show and manage it. The store
/// behind it is `@Observable`, so views reading `records` through this
/// protocol update when it changes.
public protocol TransferHistoryStoring: AnyObject, TransferHistoryGate {
    var records: [TransferRecord] { get }
    /// Off: new transfers leave no trace.
    var isRecordingEnabled: Bool { get set }
    /// Deletes every record not in `kept`, and returns the deleted ones' ids.
    func deleteAll(except kept: Set<UUID>) -> [UUID]
    /// Deletes records from before `cutoff`, and returns their ids.
    func prune(before cutoff: Date) -> [UUID]
}
