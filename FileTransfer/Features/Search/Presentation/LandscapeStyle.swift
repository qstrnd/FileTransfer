import CoreGraphics

/// How the device screen uses its two landscape columns: peers on the left,
/// curtain on the right.
nonisolated enum LandscapeStyle: Equatable {
    /// iPad and Mac: hero above the peers, curtain always open over the full
    /// height.
    case wide
    /// iPhones: the same, fitted to a low screen. The hero is a small bubble in
    /// a bar at the top, level with the ⋯ button and the curtain's top edge.
    case phone
    /// iPhone Duo, both screens: hero in the right column, above a curtain
    /// that starts closed and can be dragged open.
    case heroOverCurtain

    /// - Parameter screenSize: The whole screen, safe area included.
    init(isPhone: Bool, isRegularWidth: Bool, screenSize: CGSize) {
        // Size classes can't tell these apart: the largest iPhones and Duo's
        // inner screen are both regular width, like an iPad. The shape can:
        // Duo's screens are about 1.45 : 1, every iPhone at least 1.77 : 1.
        if isPhone {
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
        case .heroOverCurtain: max(min(size.height * 0.85, 340), size.width * 0.44)
        }
    }

    /// Just enough to set the curtain apart from the screen's edge. The hero
    /// and the ⋯ button use it too, so the three line up.
    static let phoneTopMargin: CGFloat = 4

    var curtainTopMargin: CGFloat { self == .phone ? Self.phoneTopMargin : 0 }
}
