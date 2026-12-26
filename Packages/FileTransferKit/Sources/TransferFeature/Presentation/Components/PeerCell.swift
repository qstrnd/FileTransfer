import CoreUI
import Domain
import SwiftUI

// MARK: - PeerCell

struct PeerCell: View {
    let peer: Peer
    let state: PeerConnectionState
    let onTap: () -> Void
    /// Stops a connection request that is still waiting for an answer.
    var onCancel: () -> Void = {}
    /// The minus button of a connected bubble; nil does the same as a tap.
    var onDisconnect: (() -> Void)?
    /// On the web page in a browser, not a device with the app.
    var isBrowserVisitor = false
    var isTrusted = false
    /// Offered in the bubble's menu when set.
    var onTrust: (() -> Void)?
    var size: CGFloat = 100

    // Both are driven by local state so they can fade independently
    // of the PeerConnectionState value — the cell stays in .rejected
    // visually for as long as the fade takes, even after state → .idle.
    @State private var lockOpacity: Double = 0
    @State private var rejectedRingOpacity: Double = 0

    private let ringLineWidth: CGFloat = 3
    private let rejectedFadeDuration: TimeInterval = 0.5

    private var emojiSize: CGFloat { size * 0.44 }

    var body: some View {
        Button(action: onTap) {
            VStack(spacing: 10) {
                ZStack {
                    EmojiGlyph(emoji: peer.emojiComponent, size: emojiSize)
                        .glassBubble(diameter: size, tint: state == .connected ? .connectedPeerTint : nil)

                    // Lock icon — always in the hierarchy so opacity can animate
                    // freely; only visible when lockOpacity > 0.
                    Image(systemName: "lock.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(6)
                        .background(Color.red.opacity(0.85), in: Circle())
                        .opacity(lockOpacity)

                    // Active-state rings — each embeds its own transition animation
                    // so the ZStack needs no implicit .animation(value:) modifier.
                    // This keeps rejectedRingOpacity / lockOpacity free to animate
                    // at their own duration via withAnimation in onChange.
                    if state == .connecting {
                        SpinnerRing(diameter: size - ringLineWidth)
                            .transition(.opacity.animation(.easeInOut(duration: 0.35)))
                    } else if state == .connected {
                        Circle()
                            .strokeBorder(Color.accentColor, lineWidth: ringLineWidth)
                            .frame(width: size, height: size)
                            .transition(.opacity.animation(.easeInOut(duration: 0.35)))
                    }

                    // Rejected ring — opacity-driven; animates via withAnimation
                    // in onChange so it's unaffected by any implicit animation.
                    Circle()
                        .strokeBorder(Color.red.opacity(0.7), lineWidth: 2)
                        .frame(width: size, height: size)
                        .opacity(rejectedRingOpacity)
                }
                .overlay(alignment: .bottomTrailing) {
                    if isBrowserVisitor {
                        Image(systemName: "globe")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                            .glassBubble(diameter: 28)
                            .accessibilityLabel(Text("In a browser"))
                    } else if isTrusted {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                            .glassBubble(diameter: 28)
                            .accessibilityLabel(Text("Trusted"))
                    }
                }

                Text(peer.nameComponent)
                    .font(.system(size: 14))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .buttonStyle(.plain)
        .disabled(state == .connecting)
        .modifier(PeerMenu(
            onTrust: state == .connected ? onTrust : nil,
            onDisconnect: state == .connected ? onDisconnect ?? onTap : nil))
        // Outside the button: a disabled button's label takes no taps. One badge
        // for both states, so it stays put when a request becomes a connection.
        .overlay(alignment: .top) {
            if state == .connecting || state == .connected {
                minusBadge(action: state == .connecting ? onCancel : onDisconnect ?? onTap)
                    .accessibilityLabel(state == .connecting ? Text("Cancel") : Text("Disconnect"))
                    .frame(width: size, height: size, alignment: .topLeading)
                    .offset(x: -4, y: -4)
                    .transition(
                        .scale(scale: 0.5).combined(with: .opacity)
                        .animation(.spring(duration: 0.3))
                    )
            }
        }
        .onChange(of: state) { old, new in
            switch new {
            case .rejected:
                playRejectedAnimation()  // handles ring + lock fade-in
            default:
                if old == .rejected {
                    // Defer past the ViewModel's withAnimation(.spring) transaction
                    // that triggered this state change. Without the Task, onChange
                    // fires synchronously inside that transaction and the spring
                    // animation wins over withAnimation(.easeOut) here.
                    Task { @MainActor in
                        withAnimation(.easeOut(duration: rejectedFadeDuration)) {
                            rejectedRingOpacity = 0
                            lockOpacity = 0
                        }
                    }
                }
            }
        }
    }

    // MARK: - Badge

    /// The small glass button at the bubble's corner: takes the device off,
    /// whether it's connected or still being asked.
    private func minusBadge(action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "minus")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.secondary)
                .glassBubble(diameter: 28)
        }
        .buttonStyle(.plain)
        .frame(width: 36, height: 36)
    }

    // MARK: - Animations

    private func playRejectedAnimation() {
        withAnimation(.easeIn(duration: 0.15)) { rejectedRingOpacity = 1 }
        withAnimation(.easeIn(duration: 0.2).delay(0.1)) { lockOpacity = 1 }
        // Fade-out is handled by onChange(of: state) when state → .idle,
        // so ring and lock disappear together over rejectedFadeDuration.
    }
}

// MARK: - PeerMenu

/// A connected bubble's menu; nothing for the others, whose tap says it all.
private struct PeerMenu: ViewModifier {
    let onTrust: (() -> Void)?
    let onDisconnect: (() -> Void)?

    func body(content: Content) -> some View {
        // Always there, or connecting would make a new bubble. An empty menu
        // doesn't open.
        content.contextMenu {
            if let onTrust {
                Button("Trust This Device", systemImage: "checkmark.seal", action: onTrust)
            }
            if let onDisconnect {
                Button("Disconnect", systemImage: "minus.circle", action: onDisconnect)
            }
        }
    }
}

// MARK: - SpinnerRing

private struct SpinnerRing: View {
    let diameter: CGFloat
    private let lineWidth: CGFloat = 3
    @State private var rotation: Double = 0
    @Environment(\.freezesMotion) private var freezesMotion

    var body: some View {
        Circle()
            .trim(from: 0, to: 0.75)
            .stroke(Color.accentColor.opacity(0.6),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
            .frame(width: diameter, height: diameter)
            .rotationEffect(.degrees(rotation - 90))
            .onAppear {
                guard !freezesMotion else { return }
                withAnimation(.linear(duration: 1.0).repeatForever(autoreverses: false)) {
                    rotation = 360
                }
            }
    }
}
