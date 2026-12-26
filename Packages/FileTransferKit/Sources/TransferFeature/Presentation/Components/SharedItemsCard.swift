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
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
            Spacer(minLength: 8)
            HStack(spacing: 10) {
                Button("Discard", role: .destructive, action: onDiscard)
                    .buttonStyle(SharedCardButtonStyle(isPrimary: false))
                Button(action: onSend) {
                    if connectedCount > 0 {
                        Text("Send to \(connectedCount) devices")
                    } else {
                        Text("Send")
                    }
                }
                .buttonStyle(SharedCardButtonStyle(isPrimary: true))
                // Stays tappable without devices: the tap explains what's missing.
                .opacity(connectedCount > 0 ? 1 : 0.6)
            }
        }
        .foregroundStyle(Color(.sharedCardText))
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // A solid color, unlike anything else in the curtain: what was just
        // shared has to be the first thing the user sees.
        .background(Color(.sharedCardFill), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        // The curtain's header has a fixed height, like the rest of its text.
        .dynamicTypeSize(...DynamicTypeSize.large)
        .task(id: plan.id) { thumbnail = await Self.loadThumbnail(for: plan) }
        .accessibilityElement(children: .contain)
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
                    .background(Color(.sharedCardSecondaryFill))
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

private struct SharedCardButtonStyle: ButtonStyle {
    let isPrimary: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, isPrimary ? 12 : 18)
            .frame(maxWidth: isPrimary ? .infinity : nil, minHeight: 44)
            .foregroundStyle(Color(isPrimary ? .sharedCardFill : .sharedCardText))
            .background(Color(isPrimary ? .sharedCardText : .sharedCardSecondaryFill), in: .capsule)
            .contentShape(.capsule)
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}
