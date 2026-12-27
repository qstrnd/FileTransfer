import CoreUtilities
import Domain
import SwiftUI

struct ReceivedFileAlert: View {
    let transfer: ReceivedFileTransfer?
    let thumbnailGate: any HistoryThumbnailGate
    let historyChoice: (UUID) -> Binding<ReceivedHistoryChoice>
    let onDismiss: () -> Void
    let onSaveToFiles: ([ReceivedFile]) -> Void
    let onShare: ([ReceivedFile]) -> Void

    private static func subtitle(for files: [ReceivedFile]) -> String {
        guard files.contains(where: \.url.isFolder) else { return String(localized: "sent you \(files.count) files") }
        return files.count == 1 ? String(localized: "sent you a folder") : String(localized: "sent you \(files.count) items")
    }

    var body: some View {
        ReceivedTransferAlert(
            transfer: transfer,
            senderName: { $0.senderName },
            subtitle: { Self.subtitle(for: $0.files) },
            historyChoice: historyChoice,
            content: { transfer in
                ReceivedPreview(record: transfer.record, urls: transfer.previewURLs, gate: thumbnailGate)
            },
            actionRows: { transfer in
                [
                    [
                        ReceivedAlertAction(title: String(localized: "Save to Files")) {
                            onSaveToFiles(transfer.files)
                            onDismiss()
                        },
                    ],
                    [
                        ReceivedAlertAction(title: String(localized: "Share")) {
                            onShare(transfer.files)
                            onDismiss()
                        },
                    ],
                    [
                        ReceivedAlertAction(title: String(localized: "Close")) {
                            onDismiss()
                        },
                    ],
                ]
            }
        )
    }
}
