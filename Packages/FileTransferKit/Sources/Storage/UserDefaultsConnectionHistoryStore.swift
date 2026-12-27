import Domain
import Foundation

/// Persists connection history in `UserDefaults` as JSON-encoded `ConnectionRecord` array.
public final class UserDefaultsConnectionHistoryStore: ConnectionHistoryStore {
    private let defaults: UserDefaults
    private let key = "ft.connectionHistory.records"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let records = allRecords(), current = records.map(\.withIDFromKey)
        if current != records {
            // One device can have had several IDs, by being installed again.
            save(current.sorted { $0.lastConnected > $1.lastConnected }.reduce(into: []) { kept, record in
                if let index = kept.firstIndex(where: { $0.deviceID == record.deviceID }) {
                    kept[index].earlierIDs = (kept[index].earlierIDs ?? []) + (record.earlierIDs ?? [])
                } else {
                    kept.append(record)
                }
            })
        }
    }

    public func hasConnected(to deviceID: UUID) -> Bool {
        allRecords().contains { $0.deviceID == deviceID }
    }

    public func record(_ record: ConnectionRecord) {
        var records = allRecords()
        if let idx = records.firstIndex(where: { $0.deviceID == record.deviceID }) {
            records[idx] = record   // Update timestamp for existing peer
        } else {
            records.append(record)
        }
        save(records)
    }

    public func remove(_ deviceID: UUID) {
        save(allRecords().filter { $0.deviceID != deviceID })
    }

    public func allRecords() -> [ConnectionRecord] {
        guard let data = defaults.data(forKey: key),
              let decoded = try? JSONDecoder().decode([ConnectionRecord].self, from: data)
        else { return [] }
        return decoded
    }

    private func save(_ records: [ConnectionRecord]) {
        if let data = try? JSONEncoder().encode(records) {
            defaults.set(data, forKey: key)
        }
    }
}
