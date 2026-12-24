import UIKit

extension UIColor {
    /// Behind a QR code: white in both appearances, since many cameras can't
    /// read a code that is light on dark.
    static var qrCodeBackground: UIColor {
        UIColor { _ in .white }
    }
    static var qrCodeForeground: UIColor {
        UIColor { _ in .black }
    }
    /// The glyph on the button while someone is on the page.
    static var onAccent: UIColor {
        UIColor { _ in .white }
    }
}
