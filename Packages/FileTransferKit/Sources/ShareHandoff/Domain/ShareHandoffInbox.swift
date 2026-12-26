import Foundation

/// A handoff folder found in the App Group, with its manifest when it has a
/// readable one.
public nonisolated struct ShareHandoffEntry: Equatable, Sendable {
    public let id: UUID
    /// Nil while the extension is still writing, or if it never finished.
    public let manifest: ShareHandoffManifest?
    /// Last change to the folder, to tell a share in progress from an abandoned one.
    let modifiedAt: Date

    public init(id: UUID, manifest: ShareHandoffManifest?, modifiedAt: Date) {
        self.id = id
        self.manifest = manifest
        self.modifiedAt = modifiedAt
    }
}

/// Decides which handoff to offer and which to delete. Pure: `now` is passed
/// in, so tests don't depend on the clock.
///
/// Only the newest share is offered. Sharing again before sending replaces the
/// earlier share, the way a second pick replaces the first in a picker.
public nonisolated enum ShareHandoffInbox {
    /// A share not sent within a day is dropped, so copies don't pile up.
    static let maxAge: TimeInterval = 24 * 60 * 60
    /// A folder still without a manifest after this long was abandoned.
    static let incompleteGrace: TimeInterval = 10 * 60
    /// A claimed share is kept at least this long after Send, so the history
    /// copy (made alongside the send) can finish reading it.
    static let claimedGrace: TimeInterval = 10 * 60

    public struct Triage: Equatable, Sendable {
        public let current: ShareHandoffManifest?
        /// Folders to delete: older shares, expired ones, abandoned ones.
        public let stale: [UUID]

        public init(current: ShareHandoffManifest?, stale: [UUID]) {
            self.current = current
            self.stale = stale
        }
    }

    public static func triage(_ entries: [ShareHandoffEntry], now: Date) -> Triage {
        var stale: [UUID] = []
        var candidates: [ShareHandoffManifest] = []
        for entry in entries {
            if let manifest = entry.manifest {
                if now.timeIntervalSince(manifest.createdAt) > maxAge {
                    stale.append(entry.id)
                } else {
                    candidates.append(manifest)
                }
            } else if now.timeIntervalSince(entry.modifiedAt) > incompleteGrace {
                stale.append(entry.id)
            }
        }
        let sorted = candidates.sorted { $0.createdAt > $1.createdAt }
        stale.append(contentsOf: sorted.dropFirst().map(\.id))
        return Triage(current: sorted.first, stale: stale)
    }

    /// Claimed shares that can go. The caller checks first that no send or
    /// Retry is on screen, since those read the claimed files; history keeps
    /// its own copy.
    public static func expiredClaims(_ claimed: [ShareHandoffEntry], now: Date) -> [UUID] {
        claimed.filter { now.timeIntervalSince($0.modifiedAt) > claimedGrace }.map(\.id)
    }
}
