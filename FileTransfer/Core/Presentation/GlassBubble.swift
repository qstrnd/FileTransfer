import SwiftUI

extension View {
    /// Places the view in a round Liquid Glass bubble: the identity circle in
    /// onboarding, and the hero and peer circles in Search. A tint marks a
    /// bubble as active.
    func glassBubble(diameter: CGFloat, tint: Color? = nil) -> some View {
        frame(width: diameter, height: diameter)
            .glassEffect(.regular.tint(tint).interactive(), in: Circle())
    }
}
