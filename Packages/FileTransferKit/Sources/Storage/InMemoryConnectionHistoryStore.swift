import Domain
import Foundation

/// Non-persistent `ConnectionHistoryStore` for previews and unit tests.
/// Not intended for production use.
public final class InMemoryConnectionHistoryStore: ConnectionHistoryStore {
    private var records: [ConnectionRecord] = []

    public init() {}

    public func hasConnected(to deviceID: UUID) -> Bool {
        records.contains { $0.deviceID == deviceID }
    }

    public func record(_ record: ConnectionRecord) {
        if let idx = records.firstIndex(where: { $0.deviceID == record.deviceID }) {
            records[idx] = record
        } else {
            records.append(record)
        }
    }

    public func remove(_ deviceID: UUID) {
        records.removeAll { $0.deviceID == deviceID }
    }

    public func allRecords() -> [ConnectionRecord] { records }
}
