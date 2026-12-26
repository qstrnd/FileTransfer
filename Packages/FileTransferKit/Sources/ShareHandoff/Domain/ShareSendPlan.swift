import Foundation

/// How a handoff is sent, decided from its items: text and links go as one
/// text message; attachments go as photos when every one is a photo or video,
/// otherwise all as files (the media path can't carry a PDF, while the file
/// path carries photos fine). Same rule as sharing the pasteboard.
public nonisolated struct ShareSendPlan: Equatable, Sendable {
    public enum Attachments: Equatable, Sendable {
        case none
        case media([SharedFile])
        case files([SharedFile])
    }

    /// A copied file, resolved against the handoff folder.
    public struct SharedFile: Equatable, Sendable {
        public let url: URL
        public var isVideo = false

        public init(url: URL, isVideo: Bool = false) {
            self.url = url
            self.isVideo = isVideo
        }

        /// Name without extension, for the media path's suggested name.
        public var baseName: String { url.deletingPathExtension().lastPathComponent }
    }

    public let id: UUID
    /// Texts and links joined by newlines; nil when there are none.
    public let text: String?
    public let attachments: Attachments

    var attachmentCount: Int {
        switch attachments {
        case .none: 0
        case .media(let files), .files(let files): files.count
        }
    }

    public init(manifest: ShareHandoffManifest, folder: URL) {
        id = manifest.id
        let texts = manifest.items.compactMap { $0.isAttachment ? nil : $0.text }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        text = texts.isEmpty ? nil : texts.joined(separator: "\n")

        let attached = manifest.items.filter(\.isAttachment)
        let files = attached.compactMap { item in
            item.fileName.map {
                SharedFile(url: folder.appendingPathComponent($0, isDirectory: false),
                           isVideo: item.kind == .video)
            }
        }
        if files.isEmpty {
            attachments = .none
        } else if attached.allSatisfy({ $0.kind == .image || $0.kind == .video }) {
            attachments = .media(files)
        } else {
            attachments = .files(files)
        }
    }
}
