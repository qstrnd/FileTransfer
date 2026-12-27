import CoreUI
import SwiftUI

/// The sheet behind "Send Feedback" in the ⋯ menu.
public struct FeedbackView: View {
    @Bindable public var viewModel: FeedbackViewModel
    public let onClose: () -> Void

    public init(viewModel: FeedbackViewModel, onClose: @escaping () -> Void) {
        self.viewModel = viewModel
        self.onClose = onClose
    }

    public var body: some View {
        if viewModel.state == .sent { thanks } else { form }
    }

    private var form: some View {
        // Sending works again without closing the form.
        TimelineView(.periodic(from: .now, by: 30)) { _ in
            WritingSheet(
                title: "Feedback",
                placeholder: "What went wrong, or what could be better?",
                text: $viewModel.message,
                canSend: viewModel.canSend(),
                isSending: viewModel.state == .sending,
                onSend: { Task { await viewModel.send() } },
                onCancel: onClose,
                onClear: viewModel.isEmpty || viewModel.state == .sending ? nil : { viewModel.clear() },
                notice: { notice },
                extras: { extras }
            )
        }
    }

    // MARK: - Why it can't be sent

    @ViewBuilder
    private var notice: some View {
        if let wait = viewModel.wait() {
            FeedbackNotice(symbol: "clock.fill", title: "Thanks for your feedback!", text: Text("You sent it less than 24 hours ago. You can write more now and send it in \(Self.inWords(wait)). It’s kept here."))
        } else if viewModel.state == .full {
            FeedbackNotice(symbol: "tray.full.fill", title: "Please send it later", text: Text("There’s too much feedback at the moment. Yours is kept here, and you can add to it."))
        } else if viewModel.state == .failed {
            FeedbackNotice(symbol: "exclamationmark.triangle.fill", title: "Couldn’t send your feedback", text: Text("Check your internet connection and try again. It’s kept here."))
        }
    }

    /// "5 hours", or in the last hour "20 minutes". Rounded up, so it's never
    /// too early to try.
    private static func inWords(_ wait: TimeInterval) -> String {
        let unit = wait > 3600 ? 3600.0 : 60
        return Duration.seconds((wait / unit).rounded(.up) * unit)
            .formatted(.units(allowed: [wait > 3600 ? .hours : .minutes], width: .wide))
    }

    // MARK: - Below the text

    private var extras: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScreenshotStrip(viewModel: viewModel)
            Text(viewModel.screenshots.isEmpty
                ? "The app version, device type and system version are sent along."
                : "The app version, device type and system version are sent along. Screenshots are deleted after 30 days.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 20)
        }
        .padding(.top, 12)
    }

    // MARK: - Sent

    private var thanks: some View {
        VStack(spacing: 0) {
            VStack(spacing: 14) {
                // Looks like "Sent!" after a transfer (`SendsCapsule`), larger
                // because it stands alone.
                HStack(spacing: 12) {
                    Image(systemName: "checkmark.circle.fill").font(.title).foregroundStyle(.green)
                    Text("Thank you!").font(.title3.weight(.semibold))
                }
                .padding(.leading, 16)
                .padding(.trailing, 24)
                .frame(minHeight: 60)
                .glassEffect(.regular, in: .capsule)
                .shadow(color: .black.opacity(0.16), radius: 16, y: 4)
                Text("Your feedback was sent.").foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .combine)
            Button(action: onClose) {
                Text("Done").font(.headline).frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.extraLarge)
            .padding(EdgeInsets(top: 12, leading: 20, bottom: 24, trailing: 20))
        }
    }
}

/// Says above the text why it can't be sent now.
private struct FeedbackNotice: View {
    let symbol: String
    let title: LocalizedStringKey
    let text: Text

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                text.font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(14)
        .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .accessibilityElement(children: .combine)
    }
}
