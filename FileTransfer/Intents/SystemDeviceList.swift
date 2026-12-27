import AppIntents
import Domain
import ShareHandoff
import WidgetKit

/// Tells Siri and the widget which devices they can offer.
@MainActor
enum SystemDeviceList {
    static func update() {
        FileTransferShortcuts.updateAppShortcutParameters()
        #if !targetEnvironment(macCatalyst)   // The Mac app has no widget.
        let devices = DeviceQuery.records().map { WidgetDevice(id: $0.deviceID, name: $0.displayName, earlierIDs: $0.earlierIDs) }
        if WidgetDeviceStore()?.share(devices) == true {
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetDeviceStore.widgetKind)
        }
        #endif
    }
}
