import CoreGraphics

/// How the device screen uses its two landscape columns: peers on the left,
/// curtain on the right.
nonisolated enum LandscapeStyle: Equatable {
    /// iPad and Mac: hero above the peers, curtain always open over the full
    /// height.
    case wide
    /// iPhones, a closed Duo included: the same, fitted to a low screen. The hero is a small bubble in
    /// a bar at the top, level with the ⋯ button and the curtain's top edge.
    case phone
    /// iPhone Duo's inner screen: hero in the right column, above a curtain
    /// that starts closed and can be dragged open.
    case heroOverCurtain

    /// - Parameter screenSize: The whole screen, safe area included.
    init(isPhone: Bool, isRegularWidth: Bool, screenSize: CGSize) {
        // Size classes can't tell these apart: the largest iPhones and Duo's
        // inner screen are both regular width, like an iPad. The height can:
        // Duo's inner screen is 669 pt high, every other phone screen 466 at most.
        if isPhone {
            self = screenSize.height < 560 ? .phone : .heroOverCurtain
        } else {
            self = isRegularWidth ? .wide : .heroOverCurtain
        }
    }

    /// - Parameters:
    ///   - size: The screen without its safe area.
    ///   - screenWidth: The whole screen's, safe area included.
    ///   - trailingInset: The safe area's.
    func curtainWidth(in size: CGSize, screenWidth: CGFloat, trailingInset: CGFloat) -> CGFloat {
        switch self {
        case .wide:            min(size.width * 0.44, 560)
        case .phone:
            // Half the screen, or a little less where three peers couldn't
            // stand side by side next to that. Small screens can't have both:
            // there the curtain gets what its rows need, and a closed Duo the
            // least its share buttons' names do.
            max(
                min(screenWidth / 2, size.width - curtainTrailingMargin(inset: trailingInset) - Self.threePeersWidth),
                min(366, size.width * 0.56),
                340
            )
        case .heroOverCurtain: max(min(size.height * 0.85, 340), size.width * 0.44)
        }
    }

    /// Three of `PeerGridFit`'s narrowest columns, with the grid's side insets.
    private static let threePeersWidth = 3 * PeerGridFit.minColumnWidth + 2 * PeerGridFit.sideInset

    /// Between the curtain and the safe area's trailing edge. On a phone the
    /// inset beside the camera is a margin already, so none is added to it.
    func curtainTrailingMargin(inset: CGFloat) -> CGFloat {
        self == .phone && inset >= 16 ? 0 : 16
    }

    /// Just enough to set the curtain apart from the screen's edge. The hero
    /// and the ⋯ button use it too, so the three line up.
    static let phoneTopMargin: CGFloat = 4

    var curtainTopMargin: CGFloat { self == .phone ? Self.phoneTopMargin : 0 }
}
