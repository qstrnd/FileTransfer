import SwiftUI
import UIKit

/// Items shared in from another app's share sheet, shown above the curtain
/// until the user sends or discards them. Not modal: the user still taps
/// devices in the grid to connect before tapping Send.
struct SharedItemsCard: View {
    let plan: ShareSendPlan
    let hasConnections: Bool
    let onDiscard: () -> Void
    let onSend: () -> Void

    @State private var thumbnail: UIImage?

    private let cornerRadius: CGFloat = 20

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                preview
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
                Button(role: .destructive, action: onDiscard) {
                    Text("Discard").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                Button(action: onSend) {
                    Text("Send").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                // Stays tappable without devices: the tap explains what's missing.
                .opacity(hasConnections ? 1 : 0.5)
            }
            .controlSize(.large)
        }
        .padding(16)
        .glassEffect(in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .frame(maxWidth: 420)
        .task(id: plan.id) { thumbnail = await Self.loadThumbnail(for: plan) }
        .accessibilityElement(children: .contain)
    }

    // MARK: - Preview

    @ViewBuilder
    private var preview: some View {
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
        .frame(width: 48, height: 48)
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
