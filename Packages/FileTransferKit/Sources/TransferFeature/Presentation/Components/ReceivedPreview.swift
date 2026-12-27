import CoreUI
import CoreUtilities
import Domain
import QuickLook
import SwiftUI

/// Received photos or documents the way the history shows them: the same
/// mosaic, with the name and size below. A tap opens the item in Quick Look,
/// or lists what's in it when it's a folder.
struct ReceivedPreview: View {
    let record: TransferRecord
    /// The files to show, in order.
    let urls: [URL]
    var livePhotos: Set<Int> = []
    let gate: any HistoryThumbnailGate

    @State private var opened: URL?
    @State private var openedFolder: FolderBrowserView.Root?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Mosaic(urls: urls, kind: record.type == .file ? .document : .photo, livePhotos: livePhotos, gate: gate) {
                if urls[$0].isFolder { openedFolder = .folder(urls[$0]) } else { opened = urls[$0] }
            }
            HStack(spacing: 3) {
                Text(HistoryMosaicCell.title(for: record))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let bytes = record.fileBytes {
                    Text(verbatim: "·")
                    Text(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)).layoutPriority(1)
                }
            }
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
        }
        .padding(16)
        .quickLookPreview($opened, in: urls.filter { !$0.isFolder })
        .sheet(item: $openedFolder) { folder in
            FolderBrowserView(root: folder, thumbnails: gate) { openedFolder = nil }
        }
    }

    private struct Mosaic: UIViewRepresentable {
        let urls: [URL]
        let kind: HistoryMosaicView.ContentKind
        let livePhotos: Set<Int>
        let gate: any HistoryThumbnailGate
        let onTap: (Int) -> Void

        func makeUIView(context: Context) -> HistoryMosaicView {
            let view = HistoryMosaicView()
            // SwiftUI sets the frame.
            view.translatesAutoresizingMaskIntoConstraints = true
            view.show(urls, as: kind, livePhotos: livePhotos, using: gate)
            return view
        }

        func updateUIView(_ view: HistoryMosaicView, context: Context) {
            view.onItemTap = onTap
        }

        func sizeThatFits(_ proposal: ProposedViewSize, uiView: HistoryMosaicView, context: Context) -> CGSize? {
            let width = min(proposal.width ?? MosaicLayout.maxWidth, MosaicLayout.maxWidth)
            return CGSize(width: width, height: width * MosaicLayout(itemCount: urls.count).heightRatio)
        }
    }
}
