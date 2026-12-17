import SwiftUI

/// Reminder shown while a transfer is in flight. The receiver always shows it:
/// iOS suspends a backgrounded receiver after about 30 s, stopping its server.
/// The sender shows it only when background transfers are off
/// (`TransferFeatureFlags.backgroundTransferAndLiveActivity`); otherwise its
/// uploads continue in the system's background session.
struct KeepAppOpenHint: View {
    /// Renders a single tight line for the receiving toast capsule.
    var compact = false

    var body: some View {
        Label(
            compact ? "Keep the app open" : "Keep the app open until it's done",
            systemImage: "exclamationmark.triangle.fill"
        )
        .font(compact ? .caption2.weight(.medium) : .footnote)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
    }
}
