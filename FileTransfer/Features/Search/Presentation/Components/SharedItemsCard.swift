import SwiftUI
import UIKit

/// Items shared in from another app's share sheet, shown above the curtain
/// until the user sends or discards them. Not modal: the user still taps
/// devices in the grid to connect before tapping Send.
struct SharedItemsCard: View {
    let plan: ShareSendPlan
    let hasConnections: Bool
    /// One row with symbols for buttons, for an iPhone in landscape: the full
    /// card would leave no room for the devices.
    var compact = false
    let onDiscard: () -> Void
    let onSend: () -> Void

    @State private var thumbnail: UIImage?

    var body: some View {
        Group {
            if compact { compactContent } else { fullContent }
        }
        .glassEffect(in: RoundedRectangle(cornerRadius: .dialogCardCornerRadius, style: .continuous))
        .frame(maxWidth: 420)
        .task(id: plan.id) { thumbnail = await Self.loadThumbnail(for: plan) }
        .accessibilityElement(children: .contain)
    }

    private var fullContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                preview(size: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Shared from another app")
                        .font(.headline)
                        .lineLimit(1)
                    Text(summary)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            if !hasConnections {
                Text("Select devices to send to")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 10) {
                discardButton { Text("Discard") }
                sendButton { Text("Send") }
            }
        }
        .padding(16)
    }

    /// What was shared matters more than its picture, so the thumbnail goes
    /// first where both don't fit (a closed iPhone Duo).
    private var compactContent: some View {
        ViewThatFits(in: .horizontal) {
            compactRow(showsPreview: true)
            compactRow(showsPreview: false)
        }
    }

    private func compactRow(showsPreview: Bool) -> some View {
        HStack(spacing: 8) {
            if showsPreview { preview(size: 40) }
            Text(summary)
                .font(.subheadline.weight(.semibold))
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, alignment: .leading)
            discardButton { Image(systemName: "xmark") }
                .frame(width: 48)
                .accessibilityLabel("Discard")
            sendButton { Image(systemName: "paperplane.fill") }
                .frame(width: 48)
                .accessibilityLabel("Send")
        }
        .padding(.leading, showsPreview ? 14 : 20)
        .padding([.vertical, .trailing], 8)
    }

    private func discardButton(@ViewBuilder label: () -> some View) -> some View {
        Button(role: .destructive, action: onDiscard, label: label)
            .buttonStyle(.card(.destructive))
    }

    private func sendButton(@ViewBuilder label: () -> some View) -> some View {
        Button(action: onSend, label: label)
            .buttonStyle(.card(.primary))
            // Stays tappable without devices: the tap explains what's missing.
            .opacity(hasConnections ? 1 : 0.5)
    }

    // MARK: - Preview

    private func preview(size: CGFloat) -> some View {
        Group {
            if let thumbnail {
                Image(uiImage: thumbnail)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: symbol)
                    .font(.title2)
                    .foregroundStyle(.tint)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(.tertiarySystemFill))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityHidden(true)
    }

    private var symbol: String {
        switch plan.attachments {
        case .media: "photo.on.rectangle"
        case .files: "doc.on.doc"
        case .none: plan.text.map { Self.looksLikeLink($0) } == true ? "link" : "text.alignleft"
        }
    }

    private var summary: String {
        var parts: [String] = []
        switch plan.attachments {
        case .none: break
        case .media(let files):
            // "Photos" only when there's no video among them.
            parts.append(files.contains(where: \.isVideo)
                ? String(localized: "\(files.count) items")
                : String(localized: "\(files.count) photos"))
        case .files(let files): parts.append(String(localized: "\(files.count) files"))
        }
        if plan.text != nil { parts.append(String(localized: "Text")) }
        return parts.joined(separator: " · ")
    }

    private static func looksLikeLink(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.contains(" ") && (trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://"))
    }

    /// First photo, downsampled off the main actor. Nil for videos and files.
    private static func loadThumbnail(for plan: ShareSendPlan) async -> UIImage? {
        guard case .media(let files) = plan.attachments, let url = files.first?.url else { return nil }
        return await Task.detached(priority: .userInitiated) {
            await UIImage(contentsOfFile: url.path)?.byPreparingThumbnail(ofSize: CGSize(width: 144, height: 144))
        }.value
    }
}
