import Foundation

/// A device the widget can send to.
public nonisolated struct WidgetDevice: Codable, Equatable, Sendable {
    public let id: UUID
    /// With its emoji, "🦊 Clever Fox".
    public let name: String

    public init(id: UUID, name: String) {
        self.id = id
        self.name = name
    }
}
