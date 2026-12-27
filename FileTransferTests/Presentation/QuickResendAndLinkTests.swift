@testable import CoreSystemInterfaces
@testable import CoreUI
@testable import Domain
@testable import FileTransfer
import Foundation
@testable import Storage
import SwiftUI
import Testing
@testable import TransferFeature

// MARK: - Spies

@MainActor
private final class SpyNearbyService: NearbySessionService {
    var delegate: (any NearbySessionServiceDelegate)?
    var isReceiving = false
    private(set) var connectCalls: [(peer: Peer, isReconnect: Bool)] = []
    private(set) var sendTextCalls: [(text: String, peer: Peer)] = []

    func start(displayName: String) {}
    func stop() {}
    func connect(to peer: Peer, isReconnect: Bool) { connectCalls.append((peer, isReconnect)) }
    func send(text: String, to peer: Peer) { sendTextCalls.append((text, peer)) }
    func acceptInvitation(from peer: Peer) {}
    func declineInvitation(from peer: Peer) {}
    func forget(_ peer: Peer) {}
    func sendPing(to peer: Peer) {}
    func disconnect(from peer: Peer) {}
    func refreshDiscovery() {}
}

@MainActor
private final class SpyLinkHandler: LinkHandlingGate {
    private(set) var opened: [URL] = []
    private(set) var shared: [URL] = []
    func open(_ url: URL) { opened.append(url) }
    func share(_ url: URL) { shared.append(url) }
}

@MainActor
private final class SpyToastCenter: ToastPresenting {
    private(set) var shownIDs: [AnyHashable] = []
    func show(id: AnyHashable, duration: TimeInterval?, content: AnyView) { shownIDs.append(id) }
    func hide(id: AnyHashable?) {}
}

@MainActor
private final class SilentHaptics: HapticsGate {
    func light() {}
    func heavy() {}
    func success() {}
    func warning() {}
}

@MainActor
private final class AlwaysConfirmedLocalNetwork: LocalNetworkAccessGate {
    func check(timeout: TimeInterval, onResult: @escaping (Bool) -> Void) { onResult(true) }
    func stop() {}
}

@MainActor
private final class IdlePathMonitor: NetworkPathMonitoring {
    var onChange: (() -> Void)?
    func start() {}
    func stop() {}
}

// MARK: - Tests

/// "Send to <last device>" and received links, driven through the screen's
/// view model with the nearby service stubbed out. Nothing here waits on
/// the clock: connection events are delivered directly.
@MainActor
struct QuickResendAndLinkTests {

    private struct Harness {
        let vm: SearchViewModel
        let service: SpyNearbyService
        let links: SpyLinkHandler
        let toasts: SpyToastCenter
        let history: InMemoryConnectionHistoryStore
    }

    private func makeHarness(history: InMemoryConnectionHistoryStore = .init()) -> Harness {
        let service = SpyNearbyService()
        let links = SpyLinkHandler()
        let toasts = SpyToastCenter()
        let vm = SearchViewModel(
            emoji: "🐟", name: "Fish",
            deviceID: UUID(),
            service: service,
            localNetworkAccessGate: AlwaysConfirmedLocalNetwork(),
            networkPathMonitor: IdlePathMonitor(),
            connectionHistory: history,
            historyStore: TransferHistoryStore.preview, attachmentCache: TransferAttachmentCache(),
            toastCenter: toasts,
            haptics: SilentHaptics(),
            settingsDefaults: UserDefaults(suiteName: "QuickResendAndLinkTests.\(UUID().uuidString)")!,
            linkHandler: links,
            onBack: {}
        )
        // Discovering a known device must not start an auto-reconnect here.
        vm.settings.autoConnect = .off
        return Harness(vm: vm, service: service, links: links, toasts: toasts, history: history)
    }

    /// Connects `peer` the way a tap and an accepted invitation would.
    private func connect(_ peer: Peer, in vm: SearchViewModel) {
        vm.connect(to: peer)
        vm.peerConnected(peer)
    }

    // MARK: Remembering the last device

    @Test func noSendYet_noMenuItem() {
        let h = makeHarness()
        #expect(h.vm.lastRecipientName == nil)
    }

    @Test func sendingText_remembersTheRecipient() {
        let h = makeHarness()
        let fox = Peer(displayName: "🦊 Fox", deviceID: UUID())
        h.vm.peerDiscovered(fox)
        connect(fox, in: h.vm)

        h.vm.sendText("hello")

        #expect(h.vm.lastRecipientName == "🦊 Fox")
        #expect(h.history.lastSendRecord()?.deviceID == fox.deviceID)
    }

    @Test func lastRecipientName_followsARename() {
        let history = InMemoryConnectionHistoryStore()
        let id = UUID()
        history.recordSend(to: [Peer(displayName: "🦊 Fox", deviceID: id)])
        let h = makeHarness(history: history)
        #expect(h.vm.lastRecipientName == "🦊 Fox")

        h.vm.peerDiscovered(Peer(displayName: "🦊 Swift Fox", deviceID: id))
        #expect(h.vm.lastRecipientName == "🦊 Swift Fox")
    }

    // MARK: Quick resend flow

    @Test func lastDeviceNotNearby_warnsAndDoesNotConnect() {
        let history = InMemoryConnectionHistoryStore()
        history.recordSend(to: [Peer(displayName: "🦊 Fox", deviceID: UUID())])
        let h = makeHarness(history: history)

        h.vm.quickResend()

        #expect(h.service.connectCalls.isEmpty)
        #expect(h.vm.quickSendPeer == nil)
        #expect(h.toasts.shownIDs.contains("quickSendNotNearby"))
    }

    @Test func lastDeviceAlreadyConnected_isReadyAtOnce() {
        let history = InMemoryConnectionHistoryStore()
        let fox = Peer(displayName: "🦊 Fox", deviceID: UUID())
        history.recordSend(to: [fox])
        let h = makeHarness(history: history)
        h.vm.peerDiscovered(fox)
        connect(fox, in: h.vm)
        let connectsBefore = h.service.connectCalls.count

        h.vm.quickResend()

        #expect(h.vm.quickSendPeer == fox)
        #expect(h.service.connectCalls.count == connectsBefore)
    }

    @Test func lastDeviceNearby_connectsThenAsksWhatToSend() {
        let history = InMemoryConnectionHistoryStore()
        let fox = Peer(displayName: "🦊 Fox", deviceID: UUID())
        history.recordSend(to: [fox])
        let h = makeHarness(history: history)
        h.vm.peerDiscovered(fox)

        h.vm.quickResend()

        #expect(h.service.connectCalls.map(\.peer) == [fox])
        #expect(h.service.connectCalls.first?.isReconnect == true)
        #expect(h.vm.peerStates[fox] == .connecting)
        #expect(h.vm.quickSendPeer == nil)

        h.vm.peerConnected(fox)

        #expect(h.vm.quickSendPeer == fox)
    }

    @Test func quickResendConnection_showsNoReconnectToast() {
        let history = InMemoryConnectionHistoryStore()
        let fox = Peer(displayName: "🦊 Fox", deviceID: UUID())
        history.recordSend(to: [fox])
        let h = makeHarness(history: history)
        h.vm.peerDiscovered(fox)

        h.vm.quickResend()
        h.vm.peerConnected(fox)

        #expect(h.vm.quickSendPeer == fox)
        #expect(!h.toasts.shownIDs.contains("reconnectedPeer"))
        #expect(!h.toasts.shownIDs.contains("connectionsRestored"))
    }

    @Test func declinedConnection_neverAsksWhatToSend() {
        let history = InMemoryConnectionHistoryStore()
        let fox = Peer(displayName: "🦊 Fox", deviceID: UUID())
        history.recordSend(to: [fox])
        let h = makeHarness(history: history)
        h.vm.peerDiscovered(fox)

        h.vm.quickResend()
        h.vm.peerDisconnected(fox)       // declined
        #expect(h.vm.peerStates[fox] == .rejected)

        // A later, unrelated connection to the same device doesn't pop the dialog.
        h.vm.connect(to: fox)
        h.vm.peerConnected(fox)
        #expect(h.vm.quickSendPeer == nil)
    }

    @Test func manualDisconnect_doesNotBlockAQuickResend() {
        let history = InMemoryConnectionHistoryStore()
        let fox = Peer(displayName: "🦊 Fox", deviceID: UUID())
        history.recordSend(to: [fox])
        let h = makeHarness(history: history)
        h.vm.peerDiscovered(fox)
        connect(fox, in: h.vm)
        h.vm.disconnect(from: fox)
        h.vm.peerDisconnected(fox)

        h.vm.quickResend()

        #expect(h.vm.peerStates[fox] == .connecting)
    }

    @Test func quickSend_goesOnlyToTheTarget() {
        let h = makeHarness()
        let fox = Peer(displayName: "🦊 Fox", deviceID: UUID())
        let bear = Peer(displayName: "🐻 Bear", deviceID: UUID())
        for peer in [fox, bear] {
            h.vm.peerDiscovered(peer)
            connect(peer, in: h.vm)
        }

        h.vm.sendText("only for fox", to: fox)

        #expect(h.service.sendTextCalls.map(\.peer) == [fox])
    }

    @Test func quickSend_targetNoLongerConnected_sendsNothing() {
        let h = makeHarness()
        let fox = Peer(displayName: "🦊 Fox", deviceID: UUID())
        let bear = Peer(displayName: "🐻 Bear", deviceID: UUID())
        h.vm.peerDiscovered(fox)
        h.vm.peerDiscovered(bear)
        connect(bear, in: h.vm)

        h.vm.sendText("only for fox", to: fox)

        #expect(h.service.sendTextCalls.isEmpty)
        #expect(h.toasts.shownIDs.contains("quickSendNotConnected"))
    }

    // MARK: Links

    @Test func sentLink_travelsAsPlainText() {
        let h = makeHarness()
        let fox = Peer(displayName: "🦊 Fox", deviceID: UUID())
        h.vm.peerDiscovered(fox)
        connect(fox, in: h.vm)

        h.vm.sendText("  https://example.com/page \n")

        #expect(h.service.sendTextCalls.map(\.text) == ["https://example.com/page"])
    }

    @Test func receivedLink_isNotOpenedUntilTapped() {
        let h = makeHarness()
        h.vm.messageReceived(TransferMessage(senderName: "🦊 Fox", text: "https://example.com"))

        #expect(h.vm.receivedMessage?.link?.absoluteString == "https://example.com")
        #expect(h.links.opened.isEmpty)

        h.vm.openLink(URL(string: "https://example.com")!)
        #expect(h.links.opened.map(\.absoluteString) == ["https://example.com"])
    }

    @Test func openLink_refusesAnythingButWebURLs() {
        let h = makeHarness()
        for raw in ["file:///etc/hosts", "tel:123", "myapp://do-something", "javascript:alert(1)"] {
            h.vm.openLink(URL(string: raw)!)
            h.vm.shareLink(URL(string: raw)!)
        }
        #expect(h.links.opened.isEmpty)
        #expect(h.links.shared.isEmpty)
    }
}
