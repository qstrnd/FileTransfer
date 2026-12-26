import Foundation

public extension String {
    /// Whether this is something that renders as an emoji: a scalar that does
    /// so by default, or a sequence (families, keycaps, flags). Bare digits
    /// and punctuation have an emoji property but don't count.
    nonisolated var isSingleEmoji: Bool {
        guard let first = unicodeScalars.first else { return false }
        return first.properties.isEmojiPresentation || (first.properties.isEmoji && unicodeScalars.count > 1)
    }
}
