import Foundation

/// A device the widget can send to.
public nonisolated struct WidgetDevice: Codable, Equatable, Sendable {
    public let id: UUID
    /// With its emoji, "🦊 Clever Fox".
    public let name: String
    /// What earlier versions of the app called it.
    public var earlierIDs: [UUID]? = nil

    public init(id: UUID, name: String, earlierIDs: [UUID]? = nil) {
        self.id = id
        self.name = name
        self.earlierIDs = earlierIDs
    }

    public func wasCalled(_ id: UUID) -> Bool { id == self.id || earlierIDs?.contains(id) == true }
}
