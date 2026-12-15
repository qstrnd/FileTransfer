import SwiftUI

struct ReceivedFileAlert: View {
    let transfer: ReceivedFileTransfer?
    let thumbnailGate: any HistoryThumbnailGate
    let onDismiss: () -> Void
    let onSaveToFiles: ([ReceivedFile]) -> Void
    let onShare: ([ReceivedFile]) -> Void

    var body: some View {
        ReceivedTransferAlert(
            transfer: transfer,
            senderName: { $0.senderName },
            subtitle: { String(localized: "sent you \($0.files.count) files") },
            content: { transfer in
                FilePreviewStrip(files: transfer.files, gate: thumbnailGate)
                    .frame(height: FilePreviewStrip.height(for: transfer.files.count))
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
