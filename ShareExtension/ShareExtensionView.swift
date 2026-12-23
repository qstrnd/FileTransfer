import Observation
import SwiftUI

@Observable
final class ShareExtensionModel {
    enum State { case preparing, saved, failed }
    var state: State = .preparing
}

/// What the share sheet shows while the items are copied, and if the app
/// can't be opened from the extension.
struct ShareExtensionView: View {
    var model: ShareExtensionModel
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            switch model.state {
            case .preparing:
                ProgressView()
                    .controlSize(.large)
                Text("Preparing items…")
                    .font(.headline)
            case .saved:
                status(
                    symbol: "checkmark.circle.fill",
                    title: String(localized: "Ready to send"),
                    message: String(localized: "Open FileTransfer to choose devices and send."),
                    button: String(localized: "Done")
                )
            case .failed:
                status(
                    symbol: "exclamationmark.triangle.fill",
                    title: String(localized: "Couldn’t prepare these items"),
                    message: nil,
                    button: String(localized: "Close")
                )
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemGroupedBackground))
        .animation(.default, value: model.state)
    }

    @ViewBuilder
    private func status(symbol: String, title: String, message: String?, button: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 44))
            .foregroundStyle(.tint)
        Text(title)
            .font(.headline)
            .multilineTextAlignment(.center)
        if let message {
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        Button(button, action: onClose)
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
    }
}
