import CoreUI
import Domain
import SwiftUI

/// Asks whether the same code is on both devices. Built like
/// `InvitationAlert`, with which it shares the place on screen.
struct TrustAlert: View {
    /// Pass nil to hide the alert; the view stays in the hierarchy so transitions work.
    let request: TrustDeviceUseCase.Request?
    let onConfirm: () -> Void
    let onCancel: () -> Void

    var body: some View {
        ZStack {
            if request != nil {
                Color.black.opacity(0.35)
                    .ignoresSafeArea()
                    .transition(.opacity)
            }
            if let request {
                card(request)
                    .transition(.opacity.combined(with: .scale(scale: 0.95)))
            }
        }
        .animation(.spring(duration: 0.3), value: request)
    }

    private func card(_ request: TrustDeviceUseCase.Request) -> some View {
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                Text(request.peer.emojiComponent).font(.system(size: 48))
                Text("Is this code on both devices?")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                Group {
                    if let code = request.code {
                        Text(verbatim: Self.grouped(code))
                            .font(.system(size: 40, weight: .semibold, design: .rounded).monospacedDigit())
                            .accessibilityLabel(Text(verbatim: code.map(String.init).joined(separator: " ")))
                    } else {
                        ProgressView()
                    }
                }
                .frame(height: 56)
                Text("If it is, you’re connected to \(request.peer.nameComponent) directly, with nobody in between.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 24)
            .padding(.horizontal, 20)
            .padding(.bottom, 20)

            Divider()

            HStack(spacing: 12) {
                Button("Cancel", action: onCancel)
                    .buttonStyle(.card(.secondary))
                if request.isConfirmedHere {
                    Text("Waiting for \(request.peer.nameComponent)…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                } else {
                    Button("Same Code", action: onConfirm)
                        .buttonStyle(.card(.primary))
                        .disabled(request.code == nil)
                }
            }
            .padding(16)
        }
        .glassEffect(in: RoundedRectangle(cornerRadius: .dialogCardCornerRadius, style: .continuous))
        .frame(maxWidth: 400)
        .padding(.horizontal, 36)
    }

    /// "482913" → "482 913", in the direction digits are read everywhere.
    private static func grouped(_ code: String) -> String {
        "\u{2066}\(code.prefix(3))\u{00A0}\(code.dropFirst(3))\u{2069}"
    }
}

#Preview {
    TrustAlert(request: .init(peer: Peer(displayName: "🦙 Happy Llama"), code: "482913"), onConfirm: {}, onCancel: {})
}
