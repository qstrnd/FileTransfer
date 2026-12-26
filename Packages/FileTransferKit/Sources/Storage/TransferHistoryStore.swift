import Domain
import Foundation
import SwiftData

@Observable
public final class TransferHistoryStore: TransferHistoryStoring {
    public private(set) var records: [TransferRecord] = []
    /// When false (history disabled), `add` drops incoming records entirely.
    public var isRecordingEnabled = true
    private let context: ModelContext

    public init(context: ModelContext) {
        self.context = context
        loadAll()
    }

    public func add(_ record: TransferRecord) {
        guard isRecordingEnabled else { return }
        context.insert(TransferItem(from: record))
        try? context.save()
        records.insert(record, at: 0)
    }

    public func delete(_ id: UUID) {
        records.removeAll { $0.id == id }
        let descriptor = FetchDescriptor<TransferItem>()
        if let items = try? context.fetch(descriptor),
           let item = items.first(where: { $0.id == id }) {
            context.delete(item)
            try? context.save()
        }
    }

    /// Removes every record but `kept` and returns the removed IDs, like
    /// `prune(before:)`.
    public func deleteAll(except kept: Set<UUID>) -> [UUID] {
        let ids = records.map(\.id).filter { !kept.contains($0) }
        for id in ids { delete(id) }
        return ids
    }

    /// Removes every record dated before `cutoff` and returns their IDs so the
    /// caller can drop the matching cached attachments.
    @discardableResult
    public func prune(before cutoff: Date) -> [UUID] {
        let descriptor = FetchDescriptor<TransferItem>(
            predicate: #Predicate { $0.date < cutoff }
        )
        guard let stale = try? context.fetch(descriptor), !stale.isEmpty else { return [] }
        let ids = stale.map(\.id)
        for item in stale { context.delete(item) }
        try? context.save()
        let idSet = Set(ids)
        records.removeAll { idSet.contains($0.id) }
        return ids
    }

    private func loadAll() {
        let descriptor = FetchDescriptor<TransferItem>(
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        records = (try? context.fetch(descriptor))?.map(\.asRecord) ?? []
    }
}

#if DEBUG
extension TransferHistoryStore {
    public static var preview: TransferHistoryStore {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try! ModelContainer(for: TransferItem.self, configurations: config)
        return TransferHistoryStore(context: ModelContext(container))
    }
}
#endif
