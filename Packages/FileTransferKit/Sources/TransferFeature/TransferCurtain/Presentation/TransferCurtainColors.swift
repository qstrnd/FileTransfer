import UIKit

extension UIColor {
    /// TransferCurtain's own background: primary (`.systemBackground`) in
    /// light mode, secondary (`.secondarySystemBackground`) in dark mode, so
    /// the sheet reads as an elevated surface over the darker page behind it
    /// instead of blending into a near-black scrim. Also used as the
    /// cutout/border color anywhere a view needs to blend into the curtain's
    /// background (avatar borders, badge borders, edge gradients on scroll strips).
    static var transferCurtainBackground: UIColor {
        UIColor { traits in
            traits.userInterfaceStyle == .dark ? .secondarySystemBackground : .systemBackground
        }
    }

    /// Subtle darkening veil for white/light content (peer-avatar bubbles,
    /// photo thumbnails, document cards) in history rows. Fully transparent
    /// (passthrough) in light mode; a light black wash in dark mode so bright
    /// content doesn't look glaringly out of place against the darker curtain
    /// background.
    static var curtainDarkModeVeil: UIColor {
        UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor.black.withAlphaComponent(0.16) : .clear
        }
    }

    /// Fill for history-row avatar bubbles — fixed literals, not semantic
    /// system colors. `.secondarySystemGroupedBackground` would resolve to `rgb(28,28,30)` in dark mode,
    /// identical to `transferCurtainBackground` itself, which made a
    /// single-peer bubble invisible against the curtain specifically (even
    /// though it contrasts fine against Search's much-darker page
    /// background) — these literals sidestep that collision.
    static var historyAvatarBubbleFill: UIColor {
        UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 44/255, green: 44/255, blue: 48/255, alpha: 1)
                : UIColor(red: 244/255, green: 244/255, blue: 245/255, alpha: 1)
        }
    }

    /// Behind a history row's text or link. The avatar's fill, for the same
    /// contrast with the curtain.
    static var historyTextBubbleFill: UIColor { .historyAvatarBubbleFill }

    /// Over the picture under "+N". Sits on a photo, not on the curtain, so
    /// it's dark in both appearances.
    static var historyHiddenCountDim: UIColor {
        UIColor { traits in
            UIColor(white: 0, alpha: traits.userInterfaceStyle == .dark ? 0.6 : 0.55)
        }
    }

    /// "+N" on `historyHiddenCountDim`.
    static var historyHiddenCountText: UIColor { .white }

    /// Tints the glass card for items shared from another app, enough for its
    /// text to stay readable over whatever is behind it.
    static var sharedCardGlass: UIColor {
        UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 48/255, green: 54/255, blue: 68/255, alpha: 0.6)
                : UIColor(red: 240/255, green: 243/255, blue: 248/255, alpha: 0.6)
        }
    }

    /// The card's second line. `.secondaryLabel` is too faint on tinted glass.
    static var sharedCardSubtitle: UIColor {
        UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 190/255, green: 192/255, blue: 200/255, alpha: 1)
                : UIColor(red: 84/255, green: 86/255, blue: 94/255, alpha: 1)
        }
    }

    /// The card's Send button. Deep enough for white text in both appearances.
    static var sharedCardSend: UIColor {
        UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 28/255, green: 104/255, blue: 224/255, alpha: 1)
                : UIColor(red: 0/255, green: 98/255, blue: 220/255, alpha: 1)
        }
    }

    /// Text on `sharedCardSend`.
    static var sharedCardSendText: UIColor { .white }
}
