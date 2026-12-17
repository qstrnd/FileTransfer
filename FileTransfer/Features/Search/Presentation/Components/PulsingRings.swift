import SwiftUI

struct PulsingRings: View {
    @State private var animating = false
    @Environment(\.freezesMotion) private var freezesMotion
    private let diameter: CGFloat = 128

    var body: some View {
        if freezesMotion { stillRings } else { pulsingRings }
    }

    /// The three rings at staggered points of their pulse, held still.
    private var stillRings: some View {
        ZStack {
            ForEach(0..<3, id: \.self) { i in
                let progress = 0.25 + Double(i) * 0.3
                Circle()
                    .fill(Color(red: 0.53, green: 0.71, blue: 0.96).opacity(0.25))
                    .frame(width: diameter, height: diameter)
                    .scaleEffect(1 + 1.7 * progress)
                    .opacity(1 - progress)
            }
        }
    }

    private var pulsingRings: some View {
        ZStack {
            ForEach(0..<3, id: \.self) { i in
                Circle()
                    .fill(Color(red: 0.53, green: 0.71, blue: 0.96).opacity(0.25))
                    .frame(width: diameter, height: diameter)
                    .scaleEffect(animating ? 2.7 : 1)
                    .opacity(animating ? 0 : 1)
                    .animation(
                        .easeOut(duration: 2.0)
                            .repeatForever(autoreverses: false)
                            .delay(Double(i) * 0.65),
                        value: animating
                    )
            }
        }
        .onAppear { animating = true }
    }
}
