import SwiftUI
import UIKit

struct ReceivedMediaAlert: View {
    let transfer: ReceivedMediaTransfer?
    let thumbnailGate: any ThumbnailGate
    let onDismiss: () -> Void
    let onSaveToGallery: ([ReceivedMediaItem]) async -> Bool
    let onSaveToFiles: ([ReceivedMediaItem]) -> Void
    let onShare: ([ReceivedMediaItem]) -> Void

    @State private var showSavedToast = false
    /// Items shown in the "Show all" grid sheet; nil when it is closed.
    @State private var allItems: AllItems?

    /// Thumbnails in the alert's strip before the "Show all" tile takes over.
    static let maxStripItems = 12

    private struct AllItems: Identifiable {
        let id = UUID()
        let items: [ReceivedMediaItem]
    }

    var body: some View {
        ZStack {
            ReceivedTransferAlert(
                transfer: transfer,
                senderName: { $0.senderName },
                subtitle: { _ in String(localized: "sent you media") },
                content: { mediaSection(for: $0.items) },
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
        .sheet(item: $allItems) { all in
            ReceivedMediaGrid(items: all.items, thumbnailGate: thumbnailGate) { allItems = nil }
        }
    }

    // MARK: - Media section

    @ViewBuilder
    private func mediaSection(for items: [ReceivedMediaItem]) -> some View {
        if items.count == 1, let item = items.first {
            MediaThumbnailView(item: item, gate: thumbnailGate)
                .aspectRatio(contentMode: .fit)
                .frame(maxWidth: .infinity, maxHeight: 300)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay {
                    if item.isVideo { videoOverlay.clipShape(RoundedRectangle(cornerRadius: 12)) }
                }
                .overlay(alignment: .topLeading) {
                    if item.isLivePhoto { livePhotoBadge.padding(8) }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
        } else {
            let visible = Array(items.prefix(Self.maxStripItems))
            let hiddenCount = items.count - visible.count
            ScrollView(.horizontal, showsIndicators: false) {
                // Lazy: thumbnails are decoded only as they scroll into view.
                LazyHStack(spacing: 12) {
                    ForEach(visible) { item in
                        MediaTile(item: item, gate: thumbnailGate, side: 160)
                    }
                    if hiddenCount > 0 {
                        showAllTile(hiddenCount: hiddenCount) { allItems = AllItems(items: items) }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            }
            .frame(height: 184)
        }
    }

    private func showAllTile(hiddenCount: Int, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: "square.grid.2x2.fill")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text("+\(hiddenCount)")
                    .font(.title3.weight(.semibold))
                Text("Show all")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .frame(width: 160, height: 160)
            .background(Color(.secondarySystemFill), in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Show all, \(hiddenCount) more")
    }

    private var livePhotoBadge: some View { LivePhotoBadge() }
    private var videoOverlay: some View { VideoOverlay() }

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

// MARK: - Shared tiles

/// "LIVE" capsule over a Live Photo thumbnail.
private struct LivePhotoBadge: View {
    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "livephoto")
                .font(.system(size: 12, weight: .semibold))
            Text("LIVE")
                .font(.system(size: 11, weight: .bold))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(.ultraThinMaterial, in: Capsule())
    }
}

/// Dimming + play glyph over a video thumbnail.
private struct VideoOverlay: View {
    var body: some View {
        ZStack {
            Color.black.opacity(0.3)
            Image(systemName: "play.fill")
                .foregroundStyle(.white)
                .font(.system(size: 28))
        }
    }
}

/// Square, rounded media thumbnail with video and Live Photo decorations.
private struct MediaTile: View {
    let item: ReceivedMediaItem
    let gate: any ThumbnailGate
    let side: CGFloat

    var body: some View {
        MediaThumbnailView(item: item, gate: gate)
            .scaledToFill()
            .frame(width: side, height: side)
            .clipped()
            .overlay {
                if item.isVideo { VideoOverlay().allowsHitTesting(false) }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(alignment: .topLeading) {
                if item.isLivePhoto { LivePhotoBadge().padding(6) }
            }
    }
}

// MARK: - ReceivedMediaGrid

/// Every item of a large received batch in a lazily loaded grid — the
/// alert's strip shows only the first `maxStripItems`.
private struct ReceivedMediaGrid: View {
    let items: [ReceivedMediaItem]
    let thumbnailGate: any ThumbnailGate
    let onClose: () -> Void

    private let columns = [GridItem(.adaptive(minimum: 104), spacing: 4)]

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 4) {
                    ForEach(items) { item in
                        GeometryReader { proxy in
                            MediaTile(item: item, gate: thumbnailGate, side: proxy.size.width)
                        }
                        .aspectRatio(1, contentMode: .fit)
                    }
                }
                .padding(4)
            }
            .navigationTitle("\(items.count) items")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: onClose)
                }
            }
        }
    }
}

// MARK: - MediaThumbnailView

private struct MediaThumbnailView: View {
    let item: ReceivedMediaItem
    let gate: any ThumbnailGate
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable()
            } else {
                Color.gray.opacity(0.15)
                    .overlay { ProgressView() }
            }
        }
        .task(id: item.id) {
            // Data → UIImage conversion happens here at the Presentation boundary.
            if let data = await gate.thumbnail(for: item.fileURL, isVideo: item.isVideo) {
                image = UIImage(data: data)
            }
        }
    }
}
