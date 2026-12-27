import CoreUI
import Domain
import QuickLook
import SwiftUI

/// What a sent or received folder holds, or a transfer with a folder in it: a
/// list to walk through. A tap on a file opens it.
struct FolderBrowserView: View {
    enum Root: Hashable, Identifiable {
        case folder(URL)
        /// Everything of one transfer.
        case items([URL])

        var id: Self { self }
    }

    let root: Root
    var contents: any FolderContentsGate = FolderContentsService()
    let thumbnails: any HistoryThumbnailGate
    let onClose: () -> Void

    var body: some View {
        NavigationStack {
            FolderListView(root: root, contents: contents, thumbnails: thumbnails)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button(role: .close, action: onClose) }
                }
                .navigationDestination(for: Root.self) {
                    FolderListView(root: $0, contents: contents, thumbnails: thumbnails)
                }
        }
    }
}

private struct FolderListView: View {
    let root: FolderBrowserView.Root
    let contents: any FolderContentsGate
    let thumbnails: any HistoryThumbnailGate

    /// Nil until it's read.
    @State private var items: [FolderItem]?
    @State private var opened: URL?

    var body: some View {
        List(items ?? []) { item in
            if item.isFolder {
                NavigationLink(value: FolderBrowserView.Root.folder(item.url)) { FolderItemRow(item: item, thumbnails: thumbnails) }
            } else {
                Button { opened = item.url } label: { FolderItemRow(item: item, thumbnails: thumbnails) }
                    .tint(.primary)
            }
        }
        .overlay {
            if items?.isEmpty == true { ContentUnavailableView("Empty Folder", systemImage: "folder") }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                switch root {
                case .folder(let url): ShareLink(item: url)
                case .items(let urls): ShareLink(items: urls)
                }
            }
        }
        .quickLookPreview($opened, in: (items ?? []).filter { !$0.isFolder }.map(\.url))
        .task {
            items = switch root {
            case .folder(let url): await contents.contents(of: url)
            case .items(let urls): await contents.items(at: urls)
            }
        }
    }

    private var title: String {
        switch root {
        case .folder(let url): url.lastPathComponent
        case .items(let urls): String(localized: "\(urls.count) items")
        }
    }
}

private struct FolderItemRow: View {
    let item: FolderItem
    let thumbnails: any HistoryThumbnailGate

    @State private var picture: UIImage?

    var body: some View {
        HStack(spacing: 12) {
            icon
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: item.name).lineLimit(1).truncationMode(.middle)
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .task {
            guard !item.isFolder else { return }
            picture = await thumbnails.thumbnail(for: item.url).flatMap(UIImage.init(data:))
        }
    }

    private var icon: some View {
        let type = item.isFolder ? .folderFileType : item.url.pathExtension.uppercased()
        return RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(Color(uiColor: .fileTypeWash(for: type)))
            .overlay {
                if let picture {
                    Image(uiImage: picture).resizable().scaledToFill()
                } else {
                    Image(systemName: DocumentCardView.symbolName(forExtension: type))
                        .foregroundStyle(Color(uiColor: .fileTypeTint(for: type)))
                }
            }
            .frame(width: 40, height: 40)
            .clipShape(.rect(cornerRadius: 8, style: .continuous))
            .accessibilityHidden(true)
    }

    private var detail: String {
        switch item.content {
        case .file(let bytes): ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        case .folder(let count): String(localized: "\(count) items")
        }
    }
}

/// The browser over the history, which is UIKit.
final class FolderBrowserScreen: UIHostingController<FolderBrowserView> {
    init(root: FolderBrowserView.Root, thumbnails: any HistoryThumbnailGate) {
        var close: () -> Void = {}
        super.init(rootView: FolderBrowserView(root: root, thumbnails: thumbnails) { close() })
        close = { [weak self] in self?.dismiss(animated: true) }
        modalPresentationStyle = .pageSheet
    }

    required init?(coder: NSCoder) { fatalError() }
}
