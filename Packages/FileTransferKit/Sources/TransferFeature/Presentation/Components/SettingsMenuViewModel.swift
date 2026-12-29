import Domain
import Foundation
import Observation

/// Owns the user-toggleable settings surfaced in the ⋯ menu — currently just the
/// transfer-history retention. Persists the choice, applies it to the history
/// store, and prunes expired entries when it changes and on launch.
///
/// Extracted from `SearchViewModel` so the menu is a self-contained component
/// with its own state; `SearchViewModel` composes an instance and proxies
/// `isHistoryEnabled` to it.
@Observable
public final class SettingsMenuViewModel {
    public var historyRetention: HistoryRetention {
        didSet {
            defaults.set(historyRetention.rawValue, forKey: Self.retentionKey)
            historyStore.isRecordingEnabled = historyRetention.isRecordingEnabled
            cleanHistory()
            if historyRetention != oldValue { usage?.count(.historyChanged(historyRetention)) }
            if historyRetention == .disabled, oldValue != .disabled, !historyStore.records.isEmpty {
                asksToDeleteHistory = true
            }
        }
    }

    /// History was just turned off while there are past transfers. Off only
    /// stops new ones from being kept; what's there may be wanted or not.
    var asksToDeleteHistory = false

    /// Whether new transfers are recorded to history at all.
    var isHistoryEnabled: Bool { historyRetention.isRecordingEnabled }

    /// Which devices connect by themselves as they're discovered, and are let
    /// in without the accept/decline alert.
    var autoConnect: AutoConnect {
        didSet {
            defaults.set(autoConnect.rawValue, forKey: Self.autoConnectKey)
            if autoConnect != oldValue { usage?.count(.autoConnectChanged(autoConnect)) }
        }
    }

    /// Whether files to other devices with the app are encrypted on the way.
    /// Browsers can't take part in it.
    var encryptsFiles: Bool {
        didSet {
            guard encryptsFiles != oldValue else { return }
            defaults.set(encryptsFiles, forKey: Self.encryptsFilesKey)
            applyEncryption(encryptsFiles)
            usage?.count(.encryptionChanged(encryptsFiles))
        }
    }

    private let applyEncryption: (Bool) -> Void
    private let historyStore: any TransferHistoryStoring
    private let attachmentCache: any AttachmentCacheGate
    private let defaults: UserDefaults
    private let usage: (any UsageGate)?

    static let retentionKey = "ft.historyRetentionDays"
    public static let autoConnectKey = "ft.autoConnect"
    static let encryptsFilesKey = "ft.encryptsFiles"
    /// On or off, before there were trusted devices.
    static let formerAutoConnectKey = "ft.autoConnectOnStartup"

    public init(
        historyStore: any TransferHistoryStoring,
        attachmentCache: any AttachmentCacheGate,
        defaults: UserDefaults = .standard,
        usage: (any UsageGate)? = nil,
        applyEncryption: @escaping (Bool) -> Void = { _ in }
    ) {
        self.applyEncryption = applyEncryption
        self.historyStore = historyStore
        self.attachmentCache = attachmentCache
        self.defaults = defaults
        self.usage = usage
        // Setting a property in init doesn't fire didSet, so read the persisted
        // retention here and run the launch-time clean explicitly below. When the
        // user hasn't chosen yet the key is absent (not 0), so default to 1 Month.
        let stored = defaults.object(forKey: Self.retentionKey) as? Int
        historyRetention = stored.flatMap(HistoryRetention.init(rawValue:)) ?? .month
        autoConnect = defaults.string(forKey: Self.autoConnectKey).flatMap(AutoConnect.init(rawValue:)).map(AutoConnect.effective)
            ?? (defaults.object(forKey: Self.formerAutoConnectKey) as? Bool == false ? .off : .known)
        encryptsFiles = defaults.bool(forKey: Self.encryptsFilesKey)
        applyEncryption(encryptsFiles)
        historyStore.isRecordingEnabled = historyRetention.isRecordingEnabled
        cleanHistory()
    }

    func deleteAllHistory(except kept: Set<UUID> = []) {
        for id in historyStore.deleteAll(except: kept) { attachmentCache.delete(recordID: id) }
    }

    /// Removes history entries — and their cached attachments — older than the
    /// current retention. A no-op while retention is `.forever`. Runs the
    /// filesystem folder sweep off the main actor.
    func cleanHistory() {
        guard let cutoff = historyRetention.cutoff() else { return }
        // Prune every record dated before the cutoff (covers attachment-less
        // entries like text messages), then drop their cached attachments.
        let prunedIDs = historyStore.prune(before: cutoff)
        for id in prunedIDs { attachmentCache.delete(recordID: id) }
        // Filesystem sweep by each transfer folder's creation date — cleans
        // orphaned attachment folders and backs up the record-date prune.
        Task { [weak self] in
            guard let self else { return }
            let removed = await attachmentCache.pruneAttachments(olderThan: cutoff)
            for id in removed { historyStore.delete(id) }
        }
    }
}
