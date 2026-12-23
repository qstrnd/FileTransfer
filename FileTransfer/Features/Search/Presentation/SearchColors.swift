import SwiftUI
import UIKit

extension Color {
    /// The pulsing rings around the hero avatar while searching. Drawn at 25 %
    /// opacity, the same soft blue reads on both the light and the dark
    /// background, so both branches keep the value the rings have always had.
    static var searchPulseRing: Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.53, green: 0.71, blue: 0.96, alpha: 1)
                : UIColor(red: 0.53, green: 0.71, blue: 0.96, alpha: 1)
        })
    }

    /// Tint of a connected peer's glass bubble. Follows the accent color, which
    /// has its own light and dark values.
    static var connectedPeerTint: Color { .accentColor.opacity(0.14) }
}
