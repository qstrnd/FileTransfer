import SwiftUI

/// The waves spreading from the hero's bubble while the app looks for devices.
/// They pass over every bubble, so each one fades in as it sets off: at full
/// strength from the start, it would flash on the hero.
public struct PulsingRings: View {
    public let color: Color
    @State private var animating = false
    @Environment(\.freezesMotion) private var freezesMotion
    private let diameter: CGFloat = 128

    public init(color: Color) {
        self.color = color
    }

    public var body: some View {
        ZStack {
            ForEach(0..<3, id: \.self) { i in
                if freezesMotion {
                    // The three rings at staggered points of their pulse, held still.
                    ring.modifier(RingPulse(progress: 0.25 + Double(i) * 0.3))
                } else {
                    ring
                        .modifier(RingPulse(progress: animating ? 1 : 0))
                        .animation(
                            .easeOut(duration: 2.0)
                                .repeatForever(autoreverses: false)
                                .delay(Double(i) * 0.65),
                            value: animating
                        )
                }
            }
        }
        .onAppear { animating = true }
        .accessibilityHidden(true)
    }

    private var ring: some View {
        Circle()
            .fill(color.opacity(0.25))
            .frame(width: diameter, height: diameter)
    }
}

/// A ring somewhere between setting off (0) and gone (1).
private struct RingPulse: ViewModifier, Animatable {
    var progress: Double

    nonisolated var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content
            .scaleEffect(0.8 + 1.9 * progress)
            .opacity(min(1, progress / 0.25) * (1 - progress))
    }
}
