import SwiftUI
import UIKit

/// The envelope on the thank-you screen. The blues are the app icon's, a
/// little calmer in dark mode.
extension Color {
    static let envelopeLight = adaptive(light: 0x5CC0FF, dark: 0x4BAEF0)
    static let envelopeDeep = adaptive(light: 0x1F7CF0, dark: 0x1B6FDB)
    static let envelopeInside = adaptive(light: 0x2A78DC, dark: 0x1D559F)
    static let letterPaper = adaptive(light: 0xFFFFFF, dark: 0xF4F7FC)
    static let letterLine = adaptive(light: 0xA9C6EA, dark: 0x9DBBE2)

    private static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(
                red: CGFloat(rgb >> 16 & 0xFF) / 255, green: CGFloat(rgb >> 8 & 0xFF) / 255,
                blue: CGFloat(rgb & 0xFF) / 255, alpha: 1
            )
        })
    }
}
