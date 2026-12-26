import Foundation

/// The app's side of the App Group inbox the share extension writes to.
///
/// Lives in the shared `ShareHandoff` folder rather than a feature's Domain
/// because its implementation is compiled into the extension too.
public protocol ShareHandoffInboxGate: AnyObject {
    /// Every handoff folder, complete or not.
    func entries() -> [ShareHandoffEntry]
    /// Where a handoff's files are while it waits in the inbox.
    func folderURL(for id: UUID) -> URL?
    /// Moves a handoff's files out of the App Group into the app's own
    /// temporary storage and deletes the inbox copy. Returns the new folder.
    /// The files must outlive the App Group copy: a send reads them after
    /// this returns, and Retry reads them again.
    func claim(_ id: UUID) throws -> URL
    /// Deletes a handoff folder. Missing folders are ignored.
    func remove(_ id: UUID)
    /// Folders `claim` moved out, dated when they were claimed.
    func claimedEntries() -> [ShareHandoffEntry]
    /// Deletes a claimed folder once nothing reads it any more.
    func removeClaimed(_ id: UUID)
}
