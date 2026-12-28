import CoreGraphics

/// Where a toast goes in the app's window.
nonisolated struct ToastAnchor: Equatable {
    /// Space at the top that something else uses.
    var topInset: CGFloat = 0
    /// The hero bubble's top centre, if the toast belongs above it. Otherwise
    /// it sits in the middle, below the safe area.
    var heroTop: CGPoint?

    /// Room for a text of several lines.
    static let height: CGFloat = 160
    /// Two short lines. A longer text reaches down over the hero.
    private static let usualToast: CGFloat = 58
    private static let gap: CGFloat = 4

    /// The space for the toast, which goes to its top.
    ///
    /// - Parameter titleBarIsFree: On the Mac the middle of the safe area at
    ///   the top is empty; on iPad the time and the app's name are there.
    func frame(in window: CGSize, safeAreaTop: CGFloat, titleBarIsFree: Bool) -> CGRect {
        guard let heroTop else {
            let inset = window.height > window.width ? topInset : 0
            return CGRect(x: 0, y: safeAreaTop + inset, width: window.width, height: Self.height)
        }
        // Better over the hero's edge than over what's above it.
        let top = topInset > 0
            ? safeAreaTop + topInset + Self.gap
            : max(titleBarIsFree ? Self.gap : safeAreaTop, heroTop.y - Self.gap - Self.usualToast)
        // As wide as fits around the hero without leaving the window.
        let halfWidth = max(0, min(heroTop.x, window.width - heroTop.x))
        return CGRect(x: heroTop.x - halfWidth, y: top, width: 2 * halfWidth, height: Self.height)
    }
}
