import Domain
import Foundation
import Observation

/// The history choice in the received alerts. A received item is in the
/// history from the start, unless history is off; the choice can take it out
/// again or, by turning history on, still put it in.
///
/// An item left out goes when its alert closes, so changing one's mind costs
/// nothing.
@Observable
final class ReceivedHistoryViewModel {
    /// Items whose alert is up, by record ID.
    private var open: [UUID: TransferRecord] = [:]
    private var leftOut: Set<UUID> = []
    /// The item in whose alert history was turned off, while that alert asks
    /// about the past transfers.
    var asksInAlert: UUID?

    private let settings: SettingsMenuViewModel
    private let historyStore: any TransferHistoryStoring
    private let attachmentCache: any AttachmentCacheGate

    init(settings: SettingsMenuViewModel, historyStore: any TransferHistoryStoring, attachmentCache: any AttachmentCacheGate) {
        self.settings = settings
        self.historyStore = historyStore
        self.attachmentCache = attachmentCache
    }

    func received(_ record: TransferRecord) {
        open[record.id] = record
        historyStore.add(record)
    }

    func choice(for id: UUID) -> ReceivedHistoryChoice {
        leftOut.contains(id) && settings.isHistoryEnabled ? .notThisOne : .all(settings.historyRetention)
    }

    func choose(_ choice: ReceivedHistoryChoice, for id: UUID) {
        switch choice {
        case .notThisOne:
            leftOut.insert(id)
        case .all(.disabled):
            leftOut.formUnion(open.keys)
            settings.historyRetention = .disabled
            // Asked here instead of in the menu, and only about older ones.
            guard settings.asksToDeleteHistory else { return }
            settings.asksToDeleteHistory = false
            if historyStore.records.contains(where: { open[$0.id] == nil }) { asksInAlert = id }
        case .all(let retention):
            leftOut.remove(id)
            settings.historyRetention = retention
            if let record = open[id], !isInHistory(id) { historyStore.add(record) }
        }
    }

    /// All but the items whose alert is up: those can still be kept by turning
    /// history back on, and go when their alert closes otherwise.
    func deletePastTransfers() { settings.deleteAllHistory(except: Set(open.keys)) }

    /// Whether closing the alert loses nothing.
    func keeps(_ id: UUID) -> Bool { !leftOut.contains(id) && isInHistory(id) }

    func closed(_ id: UUID) {
        guard open.removeValue(forKey: id) != nil else { return }
        if leftOut.remove(id) != nil { historyStore.delete(id) }
        // Copies are made on receipt, also while history is off.
        if !isInHistory(id) { attachmentCache.delete(recordID: id) }
        if asksInAlert == id { asksInAlert = nil }
    }

    private func isInHistory(_ id: UUID) -> Bool { historyStore.records.contains { $0.id == id } }
}
