import Domain
import SwiftUI
import UIKit

struct ReceivedMediaAlert: View {
    let transfer: ReceivedMediaTransfer?
    let thumbnailGate: any HistoryThumbnailGate
    let historyChoice: (UUID) -> Binding<ReceivedHistoryChoice>
    let onDismiss: () -> Void
    let onSaveToGallery: ([ReceivedMediaItem]) async -> Bool
    let onSaveToFiles: ([ReceivedMediaItem]) -> Void
    let onShare: ([ReceivedMediaItem]) -> Void

    @State private var showSavedToast = false

    var body: some View {
        ZStack {
            ReceivedTransferAlert(
                transfer: transfer,
                senderName: { $0.senderName },
                subtitle: { _ in String(localized: "sent you media") },
                historyChoice: historyChoice,
                content: { transfer in
                    ReceivedPreview(
                        record: transfer.record, urls: transfer.previewURLs,
                        livePhotos: Set(transfer.items.indices.filter { transfer.items[$0].isLivePhoto }),
                        gate: thumbnailGate
                    )
                },
                actionRows: { transfer in
                    [
                        [
                            ReceivedAlertAction(title: String(localized: "Save to Gallery")) {
                                saveToGallery(transfer.items)
                            },
                            ReceivedAlertAction(title: String(localized: "Save to Files")) {
                                onSaveToFiles(transfer.items)
                                onDismiss()
                            },
                        ],
                        [
                            ReceivedAlertAction(title: String(localized: "Share")) {
                                onShare(transfer.items)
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

            if showSavedToast {
                savedToast
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .padding(.top, 12)
                    .allowsHitTesting(false)
            }
        }
        .animation(.spring(duration: 0.35), value: showSavedToast)
        .onChange(of: transfer?.id) { _, newID in if newID != nil { showSavedToast = false } }
    }

    // MARK: - Toast

    private var savedToast: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .font(.system(size: 17, weight: .semibold))
            Text("Saved!")
                .font(.subheadline.weight(.semibold))
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 11)
        .background(.regularMaterial, in: Capsule())
        .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
    }

    // MARK: - Private

    private func saveToGallery(_ items: [ReceivedMediaItem]) {
        Task { @MainActor in
            let saved = await onSaveToGallery(items)
            if saved { showSavedToast = true }
            try? await Task.sleep(for: .seconds(saved ? 1.5 : 0))
            showSavedToast = false
            onDismiss()
        }
    }
}
