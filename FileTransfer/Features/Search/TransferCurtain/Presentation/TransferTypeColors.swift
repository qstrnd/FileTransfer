import UIKit

/// UIKit palette for each transfer type.
/// Referenced by `TransferActionButton` (icon and glass tint).
extension TransferType {
    var tintColor: UIColor {
        switch self {
        case .text:     .systemGreen
        case .photo:    .systemPink
        case .document: .systemBlue
        case .contact:  .systemOrange
        case .file:     .systemBlue
        }
    }
}

// MARK: - Glass

extension UIColor {
    /// This color as a wash over glass. Keeps the light and dark variants of a
    /// dynamic color.
    var glassTint: UIColor { withAlphaComponent(0.16) }
}

// MARK: - History status badge palette

/// Colors for `HistoryStatusBadge`'s "Received"/"Sent" pill — keyed by
/// `TransferDirection`, not `TransferType`, so kept separate from the palette above.
extension UIColor {
    static var historyReceivedTint: UIColor { .systemGreen }

    /// Glass tint of the "Received" label. Dense enough to keep the green text
    /// readable over any photo, while the photo still shows through.
    static var historyReceivedGlass: UIColor {
        UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.106, green: 0.224, blue: 0.161, alpha: 0.75) // #1B392A
                : UIColor(red: 0.840, green: 0.960, blue: 0.870, alpha: 0.75) // #D6F5DE
        }
    }

    static var historySentTint: UIColor {
        UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.349, green: 0.616, blue: 1.000, alpha: 1) // #599DFF
                : UIColor(red: 0.200, green: 0.480, blue: 1.000, alpha: 1) // #337AFF
        }
    }

    /// Glass tint of the "Sent" label (see `historyReceivedGlass`).
    static var historySentGlass: UIColor {
        UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.110, green: 0.173, blue: 0.259, alpha: 0.75) // #1C2C42
                : UIColor(red: 0.870, green: 0.930, blue: 1.000, alpha: 0.75) // #DEEDFF
        }
    }

    /// Glass tint behind a history row's time, where photos run under it.
    static var historyTimeGlass: UIColor { .transferCurtainBackground.withAlphaComponent(0.65) }
}
