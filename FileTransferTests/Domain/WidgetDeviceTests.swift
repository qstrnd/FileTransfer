import Foundation
@testable import ShareHandoff
import Testing

/// The widget's links may name a device; links from anywhere else may not.
struct LaunchRequestTests {
    private let device = UUID()
    private let key = "secret"

    @Test(arguments: [LaunchAction.clipboard, .latestPhoto])
    func aWidgetsLink_keepsItsDevice(action: LaunchAction) {
        let request = LaunchRequest(action: action, deviceID: device)
        #expect(LaunchRequest(url: request.url(key: key), key: key) == request)
    }

    @Test func aLinkWithoutTheRightKey_losesItsDevice() throws {
        let start = LaunchAction.clipboard.url.absoluteString
        for query in ["?device=\(device)", "?device=\(device)&key=", "?device=\(device)&key=guess", "?key=secret&device=nobody"] {
            let url = try #require(URL(string: start + query))
            #expect(LaunchRequest(url: url, key: key) == LaunchRequest(action: .clipboard))
        }
    }

    @Test func withoutAKey_noLinkNamesADevice() throws {
        let url = try #require(URL(string: "filetransfer://start/clipboard?device=\(device)&key="))
        #expect(LaunchRequest(url: url, key: nil)?.deviceID == nil)
        #expect(LaunchRequest(url: url, key: "")?.deviceID == nil)
        #expect(LaunchRequest(action: .clipboard, deviceID: device).url(key: nil) == LaunchAction.clipboard.url)
    }

    @Test func theBrowserNeedsNoDevice() {
        #expect(LaunchRequest(action: .browser, deviceID: device).url(key: key) == LaunchAction.browser.url)
    }

    @Test func otherLinks_startNothing() {
        #expect(LaunchRequest(url: ShareHandoffLink.url(for: device), key: key) == nil)
    }
}

struct WidgetDeviceStoreTests {
    private let name = "WidgetDeviceStoreTests-\(UUID().uuidString)"

    @Test func aDeviceIsFoundByItsEarlierID() throws {
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let store = WidgetDeviceStore(defaults: defaults), earlier = UUID()
        _ = store.share([WidgetDevice(id: UUID(), name: "🦊 Clever Fox", earlierIDs: [earlier])])
        #expect(store.devices.first?.wasCalled(earlier) == true && store.devices.first?.wasCalled(UUID()) == false)
    }

    @Test func sharesDevices_andSaysWhenTheyChanged() throws {
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let store = WidgetDeviceStore(defaults: defaults)
        let fox = WidgetDevice(id: UUID(), name: "🦊 Clever Fox")
        #expect(store.devices.isEmpty && store.linkKey == nil)

        #expect(store.share([fox]))
        let key = try #require(store.linkKey)
        #expect(key.count > 60)
        #expect(store.devices == [fox])

        #expect(!store.share([fox]))
        #expect(store.share([]))
        #expect(store.devices.isEmpty)
        #expect(store.linkKey == key)
    }
}
