import Domain
import SwiftUI
import UIKit

/// Shown when a text message arrives from a peer. Uses the shared
/// `ReceivedTransferAlert` chrome (header, history row, button
/// style) so it matches the media / file / contact alerts, with a selectable
/// message body and Copy / Close actions.
///
/// A message that is a single web URL is shown as a link, with Open in
/// Browser, Copy and Share. Nothing opens until the user taps Open.
struct ReceivedTextAlert: View {
    let message: TransferMessage?
    let historyChoice: (UUID) -> Binding<ReceivedHistoryChoice>
    let onDismiss: () -> Void
    /// Called right after the text is copied to the pasteboard, before the card
    /// dismisses. The caller shows the "Copied to clipboard" toast in its own
    /// window so it isn't torn down along with this alert's window — see
    /// `CopiedToast` and its `PinnedWindow` in `SearchView`.
    let onCopied: () -> Void
    /// Opens a received link. Called only from the Open button.
    var onOpenLink: (URL) -> Void = { _ in }
    var onShareLink: (URL) -> Void = { _ in }

    var body: some View {
        ReceivedTransferAlert(
            transfer: message,
            senderName: { $0.senderName },
            subtitle: { message in
                message.link == nil
                    ? String(localized: "sent you a message")
                    : String(localized: "sent you a link")
            },
            historyChoice: historyChoice,
            content: { message in
                Group {
                    if let link = message.link {
                        LinkPreviewRow(url: link)
                            .padding(12)
                            .frame(maxWidth: .infinity)
                    } else {
                        SelectableTextView(text: message.text)
                    }
                }
                // The bubble a message has in the history.
                .background(Color(.historyTextBubbleFill), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            },
            actionRows: { message in
                if let link = message.link {
                    [
                        [ReceivedAlertAction(title: String(localized: "Open in Browser")) {
                            onOpenLink(link)
                            onDismiss()
                        }],
                        [
                            ReceivedAlertAction(title: String(localized: "Copy")) { copyAndDismiss(link.absoluteString) },
                            ReceivedAlertAction(title: String(localized: "Share")) {
                                onShareLink(link)
                                onDismiss()
                            },
                        ],
                        [ReceivedAlertAction(title: String(localized: "Close")) { onDismiss() }],
                    ]
                } else {
                    [
                        [ReceivedAlertAction(title: String(localized: "Copy")) { copyAndDismiss(message.text) }],
                        [ReceivedAlertAction(title: String(localized: "Close")) { onDismiss() }],
                    ]
                }
            }
        )
    }

    // MARK: - Actions

    private func copyAndDismiss(_ text: String) {
        UIPasteboard.general.string = text
        onCopied()
        onDismiss()   // dismiss the card immediately
    }
}

// MARK: - Selectable text view

/// UITextView wrapper that gives reliable text selection inside a constrained
/// height container. SwiftUI's Text + .textSelection(.enabled) conflicts with
/// ScrollView's pan gesture recognizer, making selection unreliable.
private struct SelectableTextView: UIViewRepresentable {
    let text: String

    func makeUIView(context: Context) -> UITextView {
        let tv = UITextView()
        tv.isEditable = false
        tv.isSelectable = true
        // Non-scrolling so UITextView reports true intrinsic content size,
        // which lets SwiftUI size the card dynamically to the text height.
        tv.isScrollEnabled = false
        tv.backgroundColor = .clear
        tv.font = UIFont.preferredFont(forTextStyle: .subheadline)
        tv.adjustsFontForContentSizeCategory = true
        tv.textContainerInset = UIEdgeInsets(top: 10, left: 14, bottom: 10, right: 14)
        tv.textContainer.lineFragmentPadding = 0
        return tv
    }

    func updateUIView(_ uiView: UITextView, context: Context) {
        uiView.text = text
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        // As wide as its longest line, like the history's bubble.
        let limit = proposal.width ?? 300
        let fitting = uiView.sizeThatFits(CGSize(width: limit, height: .infinity))
        return CGSize(width: min(limit, ceil(fitting.width)), height: fitting.height)
    }
}

// MARK: - Previews

#Preview("Received") {
    ZStack {
        Color(.systemGroupedBackground).ignoresSafeArea()
        ReceivedTextAlert(
            message: TransferMessage(senderName: "🦒 Cunning Giraffe", text: "Hey, on my way! Should be there in about 10 minutes. See you soon 👋"),
            historyChoice: { _ in .constant(.all(.month)) },
            onDismiss: {},
            onCopied: {}
        )
    }
}

#Preview("Link") {
    ZStack {
        Color(.systemGroupedBackground).ignoresSafeArea()
        ReceivedTextAlert(
            message: TransferMessage(senderName: "🦊 Clever Fox", text: "https://www.apple.com/iphone/"),
            historyChoice: { _ in .constant(.all(.month)) },
            onDismiss: {},
            onCopied: {}
        )
    }
}

#Preview("Long text") {
    ZStack {
        Color(.systemGroupedBackground).ignoresSafeArea()
        ReceivedTextAlert(
            message: TransferMessage(senderName: "🐺 Puffy Wolf", text: "Lorem ipsum dolor sit amet, consectetur adipiscing elit. Sed do eiusmod tempor incididunt ut labore et dolore magna aliqua. Ut enim ad minim veniam, quis nostrud exercitation ullamco laboris nisi ut aliquip ex ea commodo consequat. Duis aute irure dolor in reprehenderit in voluptate velit esse cillum dolore eu fugiat nulla pariatur."),
            historyChoice: { _ in .constant(.all(.month)) },
            onDismiss: {},
            onCopied: {}
        )
    }
}

#Preview("Hidden") {
    ZStack {
        Color(.systemGroupedBackground).ignoresSafeArea()
        ReceivedTextAlert(message: nil, historyChoice: { _ in .constant(.all(.month)) }, onDismiss: {}, onCopied: {})
    }
}
