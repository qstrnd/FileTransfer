import Domain
import Foundation
import Observation
import ShareHandoff

/// Items shared to FileTransfer from another app's share sheet, waiting in the
/// App Group inbox for the user to pick devices and send.
///
/// `refresh` finds the newest share and deletes stale ones; `claim` takes it
/// out of the inbox to send; `discard` deletes it. Either way the App Group
/// copy is gone afterwards.
@Observable
@MainActor
final class ShareHandoffUseCase {

    /// The share on offer, with file URLs inside the inbox (for previews).
    private(set) var pending: ShareSendPlan?

    /// The device these items go to by themselves as soon as it's connected.
    private(set) var recipient: ShareRecipient?

    /// After this long, nobody expects them to leave by themselves any more:
    /// the user chooses, as with any other share.
    static let recipientWait: TimeInterval = 10 * 60

    private var pendingManifest: ShareHandoffManifest?
    private let inbox: (any ShareHandoffInboxGate)?

    /// `inbox` is nil when the App Group isn't available (missing
    /// entitlement); sharing in then simply never offers anything.
    init(inbox: (any ShareHandoffInboxGate)?) {
        self.inbox = inbox
    }

    /// Looks for a new share and cleans up old ones. `sendOnScreen` is true
    /// while a photo or file send (or its Retry) is showing: it may still be
    /// reading claimed files, so those are kept until a later refresh.
    func refresh(now: Date = .now, sendOnScreen: Bool = false) {
        guard let inbox else { return }
        if !sendOnScreen {
            ShareHandoffInbox.expiredClaims(inbox.claimedEntries(), now: now).forEach(inbox.removeClaimed)
        }
        let triage = ShareHandoffInbox.triage(inbox.entries(), now: now)
        triage.stale.forEach(inbox.remove)
        guard let manifest = triage.current, let folder = inbox.folderURL(for: manifest.id) else {
            pendingManifest = nil
            pending = nil
            recipient = nil
            return
        }
        guard manifest != pendingManifest else { return }
        pendingManifest = manifest
        recipient = now.timeIntervalSince(manifest.createdAt) < Self.recipientWait ? manifest.recipient : nil
        pending = ShareSendPlan(manifest: manifest, folder: folder)
    }

    /// Takes the pending share out of the inbox for sending: its files move
    /// to app storage, so they stay readable for the send and for Retry.
    /// Nil if there's nothing pending or the files are gone.
    func claim() -> ShareSendPlan? {
        guard let inbox, let manifest = pendingManifest else { return nil }
        pendingManifest = nil
        pending = nil
        recipient = nil
        do {
            let folder = try inbox.claim(manifest.id)
            return ShareSendPlan(manifest: manifest, folder: folder)
        } catch {
            inbox.remove(manifest.id)
            return nil
        }
    }

    /// The device didn't accept, or can't be reached: the user chooses.
    func stopWaiting() { recipient = nil }

    /// Drops the pending share and deletes its copies.
    func discard() {
        guard let manifest = pendingManifest else { return }
        inbox?.remove(manifest.id)
        recipient = nil
        pendingManifest = nil
        pending = nil
    }
}
