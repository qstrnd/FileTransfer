import SwiftUI
import UIKit

/// Colors of the small painted phones in the story. The rest of the screen
/// uses system colors and real glass.
extension Color {
    private static func story(light: UInt32, dark: UInt32) -> Color {
        func color(_ hex: UInt32) -> UIColor {
            UIColor(
                red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: 1
            )
        }
        return Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? color(dark) : color(light) })
    }

    /// The screen of a small phone.
    static let storyScreen = story(light: 0xF2F2F7, dark: 0x0A0A0C)
    static let storyCurtain = story(light: 0xFFFFFF, dark: 0x1C1C1E)
    /// Painted glass, lit from the top: a gradient between these two.
    static let storyGlassTop = story(light: 0xFFFFFF, dark: 0x303238)
    static let storyGlassBottom = story(light: 0xEEEEF4, dark: 0x1D1E21)
    static let storyGlassRim = story(light: 0xDCDDE4, dark: 0x45474E)
    static let storyHeroTop = story(light: 0xF1F8FF, dark: 0x33445A)
    static let storyHeroBottom = story(light: 0xD8E9FC, dark: 0x26354A)
    static let storyConnected = story(light: 0xD8EAFD, dark: 0x12304F)
    /// Lines standing in for text.
    static let storyLine = story(light: 0xD5D6DD, dark: 0x4A4B52)
    static let storyBezel = story(light: 0x1B1C20, dark: 0x1B1C20)
    static let storyBezelRim = story(light: 0x8D9098, dark: 0x5C5F67)
    static let storyShadow = story(light: 0x1E2850, dark: 0x000000)
}
