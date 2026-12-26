import AppIntents
import ShareHandoff
import WidgetKit

/// Tells Siri and the widget which devices they can offer.
@MainActor
enum SystemDeviceList {
    static func update() {
        FileTransferShortcuts.updateAppShortcutParameters()
        #if !targetEnvironment(macCatalyst)   // The Mac app has no widget.
        let devices = DeviceQuery.known().map { WidgetDevice(id: $0.id, name: $0.name) }
        if WidgetDeviceStore()?.share(devices) == true {
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetDeviceStore.widgetKind)
        }
        #endif
    }
}
