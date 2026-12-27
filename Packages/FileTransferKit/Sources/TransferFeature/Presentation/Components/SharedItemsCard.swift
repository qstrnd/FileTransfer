import CoreUtilities
import ShareHandoff
import SwiftUI
import UIKit

/// Items shared in from another app's share sheet. Takes the place of the
/// curtain's device count and share buttons until the user sends or discards
/// them, so it covers neither the hero, the devices nor the ad. Not modal: the
/// user still taps devices in the grid to connect before tapping Send.
struct SharedItemsCard: View {
    let plan: ShareSendPlan
    let connectedCount: Int
    /// The name of the device a shortcut sends these to by itself.
    var waitingFor: String?
    let onDiscard: () -> Void
    let onSend: () -> Void

    @State private var thumbnail: UIImage?

    var body: some View {
        // In landscape the curtain's header is lower.
        ViewThatFits(in: .vertical) {
            content(inset: 12, gap: 8)
            content(inset: 7, gap: 4)
        }
        .foregroundStyle(.primary)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .glassEffect(.regular.tint(Color(.sharedCardGlass)), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        // The curtain's header has a fixed height, like the rest of its text.
        .dynamicTypeSize(...DynamicTypeSize.large)
        .task(id: plan.id) { thumbnail = await Self.loadThumbnail(for: plan) }
        .accessibilityElement(children: .contain)
    }

    private func content(inset: CGFloat, gap: CGFloat) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                preview(size: 44)
                VStack(alignment: .leading, spacing: 1) {
                    Text(summary)
                        .font(.headline)
                    Group {
                        if let waitingFor {
                            Text("Waiting for \(waitingFor)…")
                        } else {
                            Text(connectedCount > 0 ? "Shared from another app" : "Select devices to send to")
                        }
                    }
                    .font(.subheadline)
                    .foregroundStyle(Color(.sharedCardSubtitle))
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
            Spacer(minLength: gap)
            HStack(spacing: 10) {
                Button("Discard", role: .destructive, action: onDiscard)
                    .buttonStyle(SharedCardButtonStyle(kind: .discard))
                Button(action: onSend) {
                    if connectedCount > 0 {
                        Text("Send to \(connectedCount) devices")
                    } else {
                        Text("Send")
                    }
                }
                // Stays tappable without devices: the tap explains what's missing.
                .buttonStyle(SharedCardButtonStyle(kind: connectedCount > 0 ? .send : .sendWithoutDevices))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, inset)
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
        case .files(let files): files.count == 1 && files[0].url.isDirectory ? "folder" : "doc.on.doc"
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
        case .files(let files) where files.contains(where: \.url.isDirectory):
            parts.append(files.count == 1 ? files[0].url.lastPathComponent : String(localized: "\(files.count) items"))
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

/// As in the app's dialogs, only the main action is glass: glass on glass turns muddy.
private struct SharedCardButtonStyle: ButtonStyle {
    enum Kind { case discard, send, sendWithoutDevices }
    let kind: Kind

    func makeBody(configuration: Configuration) -> some View {
        let label = configuration.label
            .font(.body.weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, kind == .discard ? 18 : 12)
            .frame(maxWidth: kind == .discard ? nil : .infinity, minHeight: 44)
            .contentShape(.capsule)
        switch kind {
        case .send:
            label
                .foregroundStyle(Color(.sharedCardSendText))
                .glassEffect(.regular.tint(Color(.sharedCardSend)).interactive(), in: .capsule)
        case .discard, .sendWithoutDevices:
            label
                .foregroundStyle(kind == .discard ? AnyShapeStyle(.primary) : AnyShapeStyle(Color(.sharedCardSubtitle).opacity(0.8)))
                .background(Color(.tertiarySystemFill), in: .capsule)
                .opacity(configuration.isPressed ? 0.7 : 1)
        }
    }
}
