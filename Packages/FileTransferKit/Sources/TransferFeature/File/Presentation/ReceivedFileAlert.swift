import Domain
import SwiftUI

struct ReceivedFileAlert: View {
    let transfer: ReceivedFileTransfer?
    let thumbnailGate: any HistoryThumbnailGate
    let historyChoice: (UUID) -> Binding<ReceivedHistoryChoice>
    let onDismiss: () -> Void
    let onSaveToFiles: ([ReceivedFile]) -> Void
    let onShare: ([ReceivedFile]) -> Void

    var body: some View {
        ReceivedTransferAlert(
            transfer: transfer,
            senderName: { $0.senderName },
            subtitle: { String(localized: "sent you \($0.files.count) files") },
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
