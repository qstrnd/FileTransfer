import CoreGraphics

/// How the device screen uses its two landscape columns: peers on the left,
/// curtain on the right.
nonisolated enum LandscapeStyle: Equatable {
    /// iPad, Mac and iPhone Duo's inner screen: hero above the peers, curtain
    /// always open over the full height.
    case wide
    /// iPhones: the same, fitted to a low screen. The hero is a small bubble in
    /// a bar at the top, level with the ⋯ button and the curtain's top edge.
    case phone
    /// iPhone Duo's outer screen: hero in the right column, above a curtain
    /// that can be dragged open.
    case heroOverCurtain

    /// - Parameter screenSize: The whole screen, safe area included.
    init(isRegularWidth: Bool, isCompactHeight: Bool, screenSize: CGSize) {
        // Height first: the largest iPhones are regular width in landscape,
        // which alone would make them look like an iPad.
        if isCompactHeight {
            // Size classes can't tell Duo's outer screen (about 1.45 : 1) from
            // an iPhone; every iPhone is at least 1.77 : 1.
            self = screenSize.width >= screenSize.height * 1.6 ? .phone : .heroOverCurtain
        } else {
            self = isRegularWidth ? .wide : .heroOverCurtain
        }
    }

    /// - Parameter size: The screen without its safe area.
    func curtainWidth(in size: CGSize) -> CGFloat {
        switch self {
        case .wide:            min(size.width * 0.44, 560)
        // The width it has on the largest iPhones, everywhere; a little over
        // half of the smallest screen.
        case .phone:           min(max(size.width * 0.44, 366), size.width * 0.56)
        case .heroOverCurtain: min(size.height * 0.85, 340)
        }
    }

    /// Just enough to set the curtain apart from the screen's edge. The hero
    /// and the ⋯ button use it too, so the three line up.
    static let phoneTopMargin: CGFloat = 4

    var curtainTopMargin: CGFloat { self == .phone ? Self.phoneTopMargin : 0 }
}
