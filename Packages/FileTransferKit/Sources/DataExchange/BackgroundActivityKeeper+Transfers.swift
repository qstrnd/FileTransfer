import CoreSystem
import Foundation

extension BackgroundActivityKeeper {
    /// Keeps the app running while something is being sent or received.
    public static func forTransfers() -> BackgroundActivityKeeper {
        BackgroundActivityKeeper(description: Description(
            // Matches `BGTaskSchedulerPermittedIdentifiers`.
            taskPrefix: "com.qstrnd.FileTransfer.transfer.",
            title: String(localized: "Transferring", comment: "Title the system shows while a transfer goes on in the background"),
            subtitle: String(localized: "Keep both devices close to each other", comment: "Under “Transferring” while a transfer goes on in the background")
        ))
    }
}
