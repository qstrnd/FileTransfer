import AppIntents
import Domain
import Foundation
import Storage

/// A device this one has connected to, as Shortcuts and Siri offer it.
struct DeviceEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Device"
    static let defaultQuery = DeviceQuery()

    let id: UUID
    /// With its emoji, "🦊 Clever Fox".
    let name: String

    var displayRepresentation: DisplayRepresentation {
        // Siri hears the name, so the emoji is only looked at.
        DisplayRepresentation(title: "\(name)", synonyms: ["\(Peer(displayName: name).nameComponent)"])
    }
}

struct DeviceQuery: EntityStringQuery {
    @MainActor
    func entities(for identifiers: [UUID]) async throws -> [DeviceEntity] {
        // Under the ID it was asked for, or a shortcut set up with an earlier
        // one wouldn't recognise it.
        let records = Self.records()
        return identifiers.compactMap { id in
            records.first { $0.wasCalled(id) }.map { DeviceEntity(id: id, name: $0.displayName) }
        }
    }

    @MainActor
    func entities(matching string: String) async throws -> [DeviceEntity] {
        Self.known().filter { $0.name.localizedStandardContains(string) }
    }

    @MainActor
    func suggestedEntities() async throws -> [DeviceEntity] { Self.known() }

    /// The one something was last sent to first.
    @MainActor
    static func known() -> [DeviceEntity] { records().map { DeviceEntity(id: $0.deviceID, name: $0.displayName) } }

    @MainActor
    static func records() -> [ConnectionRecord] {
        UserDefaultsConnectionHistoryStore().allRecords()
            .filter { $0.keyFingerprint != nil }
            .sorted { ($0.lastSent ?? $0.lastConnected) > ($1.lastSent ?? $1.lastConnected) }
    }
}
