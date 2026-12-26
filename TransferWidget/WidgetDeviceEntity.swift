import AppIntents
import ShareHandoff

/// A device in the widget's settings, or choosing one in the app each time.
struct WidgetDeviceEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Device"
    static let defaultQuery = WidgetDeviceQuery()

    /// Not a device: with it, a chosen device can be taken back.
    static let chooseInApp = WidgetDeviceEntity(id: "choose", name: "")

    let id: String
    let name: String

    var deviceID: UUID? { UUID(uuidString: id) }

    var displayRepresentation: DisplayRepresentation {
        deviceID == nil ? DisplayRepresentation(title: "Choose in the App") : DisplayRepresentation(title: "\(name)")
    }
}

struct WidgetDeviceQuery: EntityQuery {
    /// A device the app has forgotten is left out, so the widget goes back to
    /// choosing in the app.
    func entities(for identifiers: [String]) async throws -> [WidgetDeviceEntity] {
        all().filter { identifiers.contains($0.id) }
    }

    func suggestedEntities() async throws -> [WidgetDeviceEntity] { all() }

    func defaultResult() async -> WidgetDeviceEntity? { .chooseInApp }

    private func all() -> [WidgetDeviceEntity] {
        [.chooseInApp] + (WidgetDeviceStore()?.devices ?? []).map { WidgetDeviceEntity(id: $0.id.uuidString, name: $0.name) }
    }
}
