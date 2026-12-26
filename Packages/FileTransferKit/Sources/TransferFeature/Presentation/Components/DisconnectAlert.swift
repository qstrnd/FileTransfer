import CoreUI
import Domain
import SwiftUI

/// Asks before a disconnect that interrupts a transfer. Laid out like
/// `InvitationAlert`, with which it shares the place on screen.
struct DisconnectAlert: View {
    /// Pass nil to hide the alert; the view stays in the hierarchy so transitions work.
    let peers: [Peer]?
    let onDisconnect: () -> Void
    let onStay: () -> Void

    var body: some View {
        ZStack {
            if peers != nil {
                Color.black.opacity(0.35)
                    .ignoresSafeArea()
                    .allowsHitTesting(true)
                    .transition(.opacity)
            }
            if let peers {
                card(for: peers)
                    .transition(.opacity.combined(with: .scale(scale: 0.95)))
            }
        }
        .animation(.spring(duration: 0.3), value: peers?.map(\.id))
    }

    private func card(for peers: [Peer]) -> some View {
        VStack(spacing: 0) {
            VStack(spacing: 6) {
                Text(peers.prefix(3).map(\.emojiComponent).joined())
                    .font(.system(size: 48))
                Group {
                    if peers.count == 1 {
                        Text("Disconnect from \(peers[0].nameComponent)?")
                    } else {
                        Text("Disconnect from all devices?")
                    }
                }
                .font(.headline)
                .foregroundStyle(.primary)
                .multilineTextAlignment(.center)
                Text("A transfer is still running. It stops now and goes on when you connect again.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.top, 24)
            .padding(.horizontal, 20)
            .padding(.bottom, 20)

            Divider()

            // Below each other: side by side, the texts are too long in some languages.
            VStack(spacing: 10) {
                Button("Stay Connected", action: onStay)
                    .buttonStyle(.card(.primary))
                Button("Disconnect", action: onDisconnect)
                    .buttonStyle(.card(.destructive))
            }
            .padding(16)
        }
        .glassEffect(in: RoundedRectangle(cornerRadius: .dialogCardCornerRadius, style: .continuous))
        .frame(maxWidth: 400)
        .padding(.horizontal, 36)
    }
}

#Preview {
    ZStack {
        Color(.systemGroupedBackground).ignoresSafeArea()
        DisconnectAlert(peers: [Peer(displayName: "🦊 Swift Fox")], onDisconnect: {}, onStay: {})
    }
}
