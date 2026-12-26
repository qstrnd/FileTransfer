import SwiftUI

extension View {
    /// Places the view in a round Liquid Glass bubble. A tint marks it as active.
    public func glassBubble(diameter: CGFloat, tint: Color? = nil) -> some View {
        frame(width: diameter, height: diameter)
            .glassEffect(.regular.tint(tint).interactive(), in: Circle())
    }
}
