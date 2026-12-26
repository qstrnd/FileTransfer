import SwiftUI

/// Capsule button for the glass dialog cards. Only the main action is glass:
/// neutral glass on a glass card has no visible edge, so the others get a
/// soft fill.
public struct CardButtonStyle: ButtonStyle {
    public enum Kind { case primary, secondary, destructive }

    public let kind: Kind

    public func makeBody(configuration: Configuration) -> some View {
        let label = configuration.label
            .font(.body.weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .contentShape(Capsule())
        switch kind {
        case .primary:
            label
                .foregroundStyle(.white)
                .glassEffect(.regular.tint(.accentColor).interactive(), in: Capsule())
        case .secondary, .destructive:
            label
                .foregroundStyle(kind == .destructive ? AnyShapeStyle(.red) : AnyShapeStyle(.primary))
                .background(Color(.tertiarySystemFill), in: Capsule())
                .opacity(configuration.isPressed ? 0.6 : 1)
        }
    }
}

extension ButtonStyle where Self == CardButtonStyle {
    public static func card(_ kind: CardButtonStyle.Kind) -> CardButtonStyle { CardButtonStyle(kind: kind) }
}

extension CGFloat {
    /// Corner radius of the dialog cards, concentric with the capsule buttons
    /// 16 pt inside them.
    public static let dialogCardCornerRadius: CGFloat = 36
}
