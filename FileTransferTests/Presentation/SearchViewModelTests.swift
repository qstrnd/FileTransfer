@testable import CoreSystemInterfaces
@testable import CoreUI
@testable import Domain
@testable import FileTransfer
import Foundation
@testable import ShareHandoff
@testable import Storage
import SwiftUI
import Testing
@testable import TransferFeature

// MARK: - Spy

@MainActor
private final class SpyNearbyService: NearbySessionService {
    var delegate: (any NearbySessionServiceDelegate)?
    var isReceiving = false
    /// Whether an interrupted incoming transfer can go on later.
    var keepsPartialTransfers = false
    func setAside(transferID: String) -> Bool { keepsPartialTransfers }

    private(set) var startCallCount = 0
    private(set) var stopCallCount = 0
    private(set) var acceptCallCount = 0
    private(set) var declineCallCount = 0
    private(set) var pingCalls: [Peer] = []
    private(set) var disconnectCalls: [Peer] = []
    private(set) var connectCalls: [(peer: Peer, isReconnect: Bool)] = []
    private(set) var sendTextCalls: [(text: String, peer: Peer)] = []

    private(set) var startedAs: [String] = []
    func start(displayName: String) { startCallCount += 1; startedAs.append(displayName) }
    func stop() { stopCallCount += 1 }
    func connect(to peer: Peer, isReconnect: Bool) { connectCalls.append((peer, isReconnect)) }
    func send(text: String, to peer: Peer) { sendTextCalls.append((text, peer)) }
    func acceptInvitation(from peer: Peer) { acceptCallCount += 1 }
    func declineInvitation(from peer: Peer) { declineCallCount += 1 }
    func forget(_ peer: Peer) {}
    private(set) var cancelCalls: [Peer] = []
    func cancelConnection(to peer: Peer) { cancelCalls.append(peer) }
    func sendPing(to peer: Peer) { pingCalls.append(peer) }
    private(set) var comparisonAnswers: [Bool] = []
    func answerComparison(_ matches: Bool, to peer: Peer) { comparisonAnswers.append(matches) }
    func disconnect(from peer: Peer) { disconnectCalls.append(peer) }
    /// Runs when the view model rescans; stands in for the peers still nearby.
    var onRefreshDiscovery: () -> Void = {}
    private(set) var refreshDiscoveryCallCount = 0
    func refreshDiscovery() {
        refreshDiscoveryCallCount += 1
        onRefreshDiscovery()
    }
}

@MainActor
private final class SpyLocalNetworkAccessGate: LocalNetworkAccessGate {
    private(set) var checkCallCount = 0
    var result = true
    func check(timeout: TimeInterval, onResult: @escaping (Bool) -> Void) {
        checkCallCount += 1
        onResult(result)
    }
    func stop() {}
}

@MainActor
private final class SpyNetworkPathMonitor: NetworkPathMonitoring {
    var onChange: (() -> Void)?
    private(set) var startCallCount = 0
    private(set) var stopCallCount = 0
    func start() { startCallCount += 1 }
    func stop() { stopCallCount += 1 }
}

@MainActor
private final class SpyToastCenter: ToastPresenting {
    private(set) var shownIDs: [AnyHashable] = []
    private(set) var hiddenIDs: [AnyHashable?] = []

    func show(id: AnyHashable, duration: TimeInterval?, content: AnyView) { shownIDs.append(id) }
    func hide(id: AnyHashable?) { hiddenIDs.append(id) }
}

@MainActor
private final class SpyHapticsGate: HapticsGate {
    private(set) var lightCallCount = 0
    private(set) var heavyCallCount = 0
    private(set) var successCallCount = 0
    private(set) var warningCallCount = 0
    func light() { lightCallCount += 1 }
    func heavy() { heavyCallCount += 1 }
    func success() { successCallCount += 1 }
    func warning() { warningCallCount += 1 }
}

private final class SpyAttachmentCache: AttachmentCacheGate, @unchecked Sendable {
    private(set) var deleted: [UUID] = []
    func cache(_ urls: [URL], names: [String?], forRecord id: UUID) async -> [URL] { urls }
    func fileBytes(for urls: [URL]) -> Int64 { 0 }
    func delete(recordID id: UUID) { deleted.append(id) }
}

// MARK: - Tests

@MainActor
struct SearchViewModelTests {

    private let myDeviceID = UUID()

    /// A throwaway defaults suite per VM so settings (retention, auto-connect)
    /// never touch — or leak between — the shared standard defaults.
    private func isolatedDefaults() -> UserDefaults {
        UserDefaults(suiteName: "SearchViewModelTests.\(UUID().uuidString)")!
    }

    private func makeVM(
        history: InMemoryConnectionHistoryStore = .init()
    ) -> (SearchViewModel, SpyNearbyService) {
        let service = SpyNearbyService()
        let vm = SearchViewModel(
            emoji: "🐟", name: "Fish",
            deviceID: myDeviceID,
            service: service,
            localNetworkAccessGate: SpyLocalNetworkAccessGate(),
            networkPathMonitor: SpyNetworkPathMonitor(),
            connectionHistory: history,
            historyStore: TransferHistoryStore.preview, attachmentCache: TransferAttachmentCache(),
            haptics: SpyHapticsGate(),
            settingsDefaults: isolatedDefaults(),
            // A machine that's held up for half a minute mustn't end them.
            requestTimeout: .seconds(3600),
            onBack: {}
        )
        return (vm, service)
    }

    private func makeVMWithToast(
        history: InMemoryConnectionHistoryStore = .init()
    ) -> (SearchViewModel, SpyNearbyService, SpyToastCenter) {
        let service = SpyNearbyService()
        let toastCenter = SpyToastCenter()
        let vm = SearchViewModel(
            emoji: "🐟", name: "Fish",
            deviceID: myDeviceID,
            service: service,
            localNetworkAccessGate: SpyLocalNetworkAccessGate(),
            networkPathMonitor: SpyNetworkPathMonitor(),
            connectionHistory: history,
            historyStore: TransferHistoryStore.preview, attachmentCache: TransferAttachmentCache(),
            toastCenter: toastCenter,
            haptics: SpyHapticsGate(),
            settingsDefaults: isolatedDefaults(),
            // A machine that's held up for half a minute mustn't end them.
            requestTimeout: .seconds(3600),
            onBack: {}
        )
        return (vm, service, toastCenter)
    }

    // MARK: - Staying connected inside the app

    @Test func coveringTheScreenKeepsConnections() {
        let (vm, service) = makeVM()
        let owl = peer("🦉 Owl")
        vm.start()
        vm.peerDiscovered(owl)
        vm.peerStates[owl] = .connecting
        vm.peerConnected(owl)
        // A picker, the viewer or the story closes, and the screen appears again.
        vm.start()
        #expect(service.startCallCount == 1 && service.stopCallCount == 0)
        #expect(vm.connectedPeers == [owl])
    }

    @Test func editingTheProfileKeepsConnections_andTellsTheNewName() {
        let (vm, service) = makeVM()
        let owl = peer("🦉 Owl")
        vm.start()
        vm.peerDiscovered(owl)
        vm.peerStates[owl] = .connecting
        vm.peerConnected(owl)
        vm.goBack()
        vm.changeProfile(emoji: "🐟", name: "Fish")
        #expect(service.startedAs == ["🐟 Fish"])
        vm.changeProfile(emoji: "🐙", name: "Octopus")
        #expect(service.startedAs == ["🐟 Fish", "🐙 Octopus"] && service.stopCallCount == 0)
        #expect(vm.connectedPeers == [owl] && vm.name == "Octopus")
    }

    private func peer(_ name: String = "🐟 Fish") -> Peer {
        Peer(displayName: name, deviceID: UUID(), keyFingerprint: "key")
    }

    /// Polls `condition` until it holds or the timeout elapses. Needed because all
    /// @MainActor test bodies share one actor, so a fixed sleep can't reliably
    /// bound when a deferred reconnect Task actually resumes under parallel load.
    /// Polls `condition` every 20 ms for up to `timeout` worth of polls.
    ///
    /// Counts polls rather than reading a clock on purpose: CI sometimes stalls
    /// the whole test process for 40+ s. A wall-clock deadline expires during
    /// such a stall, and the first poll after it gives up before the app's own
    /// queued tasks have run. Counted polls only advance when this task actually
    /// runs, so a stall pauses the wait instead of using it up.
    private func waitUntil(
        timeout: Duration = .seconds(5),
        _ condition: () -> Bool
    ) async -> Bool {
        let interval = Duration.milliseconds(20)
        let polls = Int(timeout / interval)
        for _ in 0..<polls {
            if condition() { return true }
            try? await Task.sleep(for: interval)
        }
        return condition()
    }

    // MARK: - Auto-reconnect

    @Test func manualDisconnect_suppressesAutoReconnect() async throws {
        // After a manual disconnect, a peer re-appearing in the same session must NOT
        // be auto-reconnected, even when all other conditions (known peer history,
        // isReturningFromBackground) would normally cause reconnect to fire.
        let history = InMemoryConnectionHistoryStore()
        let peerID = UUID()
        history.record(ConnectionRecord(deviceID: peerID, displayName: "🐟 Fish", lastConnected: .now, keyFingerprint: "key"))
        let (vm, service) = makeVM(history: history)
        let p = Peer(displayName: "🐟 Fish", deviceID: peerID, keyFingerprint: "key")

        // handleForeground sets isReturningFromBackground = true so that — without
        // the suppression fix — auto-reconnect would fire on the next peerDiscovered.
        vm.handleForeground()

        // Simulate a successful connection without calling peerDiscovered, which
        // would create a dangling reconnect Task that could corrupt the assertion.
        vm.peerStates[p] = .connecting
        vm.peerConnected(p)

        // User manually disconnects — the event under test.
        vm.disconnect(from: p)
        vm.peerDisconnected(p)

        let connectsBefore = service.connectCalls.count

        // Peer leaves and re-appears within the same session.
        vm.peerLost(p)
        vm.peerDiscovered(p)

        // Allow the 500 ms reconnect window to elapse; if a Task were created
        // it would have called connect by now.
        try await Task.sleep(for: .milliseconds(700))

        #expect(service.connectCalls.count == connectsBefore,
                "no new connect expected after manual disconnect")
    }

    // MARK: - Auto-connect On Startup toggle

    @Test func autoConnectOn_discoveringKnownPeer_autoReconnects() async throws {
        // Positive control: with the toggle on (default), discovering a known
        // peer while returning from background triggers an auto-reconnect.
        let history = InMemoryConnectionHistoryStore()
        let peerID = UUID()
        history.record(ConnectionRecord(deviceID: peerID, displayName: "🐟 Fish", lastConnected: .now, keyFingerprint: "key"))
        let (vm, service) = makeVM(history: history)
        vm.handleForeground()   // isReturningFromBackground bypasses the UUID tiebreaker
        let p = Peer(displayName: "🐟 Fish", deviceID: peerID, keyFingerprint: "key")

        vm.peerDiscovered(p)

        // The reconnect waits out a 500 ms settle delay on the main actor.
        let reconnected = await waitUntil {
            service.connectCalls.contains { $0.isReconnect }
        }
        #expect(reconnected)
    }

    @Test func autoConnectOff_discoveringKnownPeer_doesNotAutoReconnect() async throws {
        // Same setup, but the toggle is off → no auto-reconnect is initiated.
        let history = InMemoryConnectionHistoryStore()
        let peerID = UUID()
        history.record(ConnectionRecord(deviceID: peerID, displayName: "🐟 Fish", lastConnected: .now, keyFingerprint: "key"))
        let (vm, service) = makeVM(history: history)
        vm.settings.autoConnect = .off
        vm.handleForeground()
        let p = Peer(displayName: "🐟 Fish", deviceID: peerID, keyFingerprint: "key")

        vm.peerDiscovered(p)
        try await Task.sleep(for: .milliseconds(700))

        #expect(service.connectCalls.isEmpty)
    }

    @Test func autoConnectOff_reconnectInvitationFromKnownPeer_fallsBackToManualAlert() {
        // A known peer's reconnect invitation is auto-accepted only when the
        // toggle is on; off → show the manual accept/decline alert instead.
        let history = InMemoryConnectionHistoryStore()
        let peerID = UUID()
        history.record(ConnectionRecord(deviceID: peerID, displayName: "🐟 Fish", lastConnected: .now, keyFingerprint: "key"))
        let (vm, service) = makeVM(history: history)
        vm.settings.autoConnect = .off
        let p = Peer(displayName: "🐟 Fish", deviceID: peerID, keyFingerprint: "key")
        vm.peerDiscovered(p)

        vm.reconnectInvitationReceived(from: p)

        #expect(service.acceptCallCount == 0)
        #expect(vm.peerStates[p] != .connected)
        #expect(vm.pendingInvitationFrom == p)
    }

    // MARK: - closeWindowsForSharedItems

    @Test func sharedItems_closeWhatIsAlsoInTheHistory() {
        let (vm, _) = makeVM()
        vm.settings.historyRetention = .month
        vm.messageReceived(TransferMessage(senderName: "🦊 Fox", text: "Hi"))
        vm.pendingInvitationFrom = peer()

        vm.closeWindowsForSharedItems()

        #expect(vm.receivedMessage == nil)
        // Someone is waiting for that answer.
        #expect(vm.pendingInvitationFrom != nil)
    }

    @Test func sharedItems_keepReceivedTextWhenNothingElseHasIt() {
        let (vm, _) = makeVM()
        vm.settings.historyRetention = .disabled
        vm.messageReceived(TransferMessage(senderName: "🦊 Fox", text: "Hi"))

        vm.closeWindowsForSharedItems()

        #expect(vm.receivedMessage != nil)
    }

    /// Told directly, because the screen under a full-screen viewer isn't
    /// updated until the viewer is gone.
    @Test func sharedItems_closeOpenScreensOncePerShare() {
        let inbox = FakeShareInbox()
        var closed = 0
        let vm = SearchViewModel(
            emoji: "🐟", name: "Fish",
            deviceID: myDeviceID,
            service: SpyNearbyService(),
            localNetworkAccessGate: SpyLocalNetworkAccessGate(),
            networkPathMonitor: SpyNetworkPathMonitor(),
            connectionHistory: InMemoryConnectionHistoryStore(),
            historyStore: TransferHistoryStore.preview, attachmentCache: TransferAttachmentCache(),
            haptics: SpyHapticsGate(),
            settingsDefaults: isolatedDefaults(),
            shareInbox: inbox,
            closeScreens: { closed += 1 },
            onBack: {}
        )

        vm.refreshSharedItems()
        #expect(closed == 0, "nothing was shared")

        inbox.share()
        vm.refreshSharedItems()
        vm.refreshSharedItems()
        #expect(vm.pendingSharedItems != nil && closed == 1)

        inbox.share()
        vm.refreshSharedItems()
        #expect(closed == 2)
    }

    // MARK: - Sent by a shortcut

    private func makeShortcutVM(_ inbox: FakeShareInbox, _ service: SpyNearbyService) -> SearchViewModel {
        SearchViewModel(
            emoji: "🐟", name: "Fish", deviceID: myDeviceID, service: service,
            localNetworkAccessGate: SpyLocalNetworkAccessGate(), networkPathMonitor: SpyNetworkPathMonitor(),
            connectionHistory: InMemoryConnectionHistoryStore(),
            historyStore: TransferHistoryStore.preview, attachmentCache: TransferAttachmentCache(),
            haptics: SpyHapticsGate(), settingsDefaults: isolatedDefaults(), shareInbox: inbox,
            closeScreens: {}, onBack: {}
        )
    }

    @Test func aShortcut_waitsForItsDevice_connects_andSendsOnlyToIt() {
        let inbox = FakeShareInbox(), service = SpyNearbyService()
        let vm = makeShortcutVM(inbox, service)
        let fox = peer("🦊 Fox"), owl = peer("🦉 Owl")
        vm.peerDiscovered(owl)
        vm.connect(to: owl)
        vm.peerConnected(owl)
        inbox.share(for: ShareRecipient(deviceID: fox.deviceID!, displayName: fox.displayName))
        vm.refreshSharedItems()
        #expect(vm.sharedItemsRecipient != nil && service.connectCalls.count == 1)
        vm.peerDiscovered(fox)
        #expect(service.connectCalls.last?.peer == fox && service.sendTextCalls.isEmpty)
        vm.peerConnected(fox)
        #expect(service.sendTextCalls.map(\.peer) == [fox] && vm.pendingSharedItems == nil)
    }

    @Test func aShortcut_whoseDeviceDeclines_leavesTheChoice() {
        let inbox = FakeShareInbox(), service = SpyNearbyService()
        let vm = makeShortcutVM(inbox, service)
        let fox = peer("🦊 Fox")
        vm.peerDiscovered(fox)
        inbox.share(for: ShareRecipient(deviceID: fox.deviceID!, displayName: fox.displayName))
        vm.refreshSharedItems()
        vm.peerDisconnected(fox)
        #expect(vm.sharedItemsRecipient == nil && vm.pendingSharedItems != nil && service.sendTextCalls.isEmpty)
        vm.peerDiscovered(fox)
        #expect(service.connectCalls.count == 1, "asked once is enough")
    }

    // MARK: - Turning history off

    private func record(_ store: TransferHistoryStore) -> TransferRecord {
        let record = TransferRecord(peers: [peer("🦊 Fox")], direction: .received, type: .text, detail: "Hi")
        store.add(record)
        return record
    }

    private func makeSettings(_ store: TransferHistoryStore, _ cache: SpyAttachmentCache = .init()) -> SettingsMenuViewModel {
        SettingsMenuViewModel(historyStore: store, attachmentCache: cache, defaults: isolatedDefaults())
    }

    @Test func encryptingFilesIsOffAtFirst_andRemembered() {
        let defaults = isolatedDefaults()
        var applied: [Bool] = []
        func settings() -> SettingsMenuViewModel {
            SettingsMenuViewModel(historyStore: TransferHistoryStore.preview, attachmentCache: SpyAttachmentCache(), defaults: defaults) { applied.append($0) }
        }
        let first = settings()
        #expect(!first.encryptsFiles)
        first.encryptsFiles = true
        #expect(settings().encryptsFiles)
        #expect(applied == [false, true, true])
    }

    @Test func turningHistoryOff_asksAboutPastTransfersAndKeepsThemUntilAnswered() {
        let store = TransferHistoryStore.preview
        _ = record(store)
        let settings = makeSettings(store)

        settings.historyRetention = .week
        #expect(!settings.asksToDeleteHistory)
        settings.historyRetention = .disabled

        #expect(settings.asksToDeleteHistory)
        #expect(!store.isRecordingEnabled)
        #expect(store.records.count == 1)
    }

    @Test func turningHistoryOff_withNothingKept_asksNothing() {
        let settings = makeSettings(.preview)
        settings.historyRetention = .disabled
        #expect(!settings.asksToDeleteHistory)
    }

    @Test func deletingAllHistory_removesRecordsAndTheirFiles() {
        let store = TransferHistoryStore.preview
        let ids = Set([record(store).id, record(store).id])
        let cache = SpyAttachmentCache()

        makeSettings(store, cache).deleteAllHistory()

        #expect(store.records.isEmpty)
        #expect(Set(cache.deleted) == ids)
    }

    // MARK: - History choice in the received alert

    private struct Received {
        let store: TransferHistoryStore
        let cache: SpyAttachmentCache
        let settings: SettingsMenuViewModel
        let history: ReceivedHistoryViewModel
        let item: TransferRecord
    }

    private func receive(whileKeeping retention: HistoryRetention = .month, older: Bool = false) -> Received {
        let store = TransferHistoryStore.preview
        let cache = SpyAttachmentCache()
        if older { _ = record(store) }
        let settings = makeSettings(store, cache)
        settings.historyRetention = retention
        settings.asksToDeleteHistory = false
        let history = ReceivedHistoryViewModel(settings: settings, historyStore: store, attachmentCache: cache)
        let item = TransferRecord(peers: [peer()], direction: .received, type: .text, detail: "New")
        history.received(item)
        return Received(store: store, cache: cache, settings: settings, history: history, item: item)
    }

    @Test func notThisOne_leavesOutOnlyThatTransfer_onceItsAlertCloses() {
        let r = receive(older: true)
        r.history.choose(.notThisOne, for: r.item.id)
        #expect(r.history.choice(for: r.item.id) == .notThisOne)
        #expect(r.store.records.count == 2)

        r.history.closed(r.item.id)

        #expect(r.store.records.count == 1)
        #expect(r.cache.deleted == [r.item.id])
        #expect(r.settings.historyRetention == .month)
        #expect(r.history.asksInAlert == nil)
    }

    @Test func choosingATimeAgain_keepsTheTransfer() {
        let r = receive()
        r.history.choose(.notThisOne, for: r.item.id)
        r.history.choose(.all(.week), for: r.item.id)
        r.history.closed(r.item.id)
        #expect(r.store.records.map(\.id) == [r.item.id])
        #expect(r.settings.historyRetention == .week)
        #expect(r.cache.deleted.isEmpty)
    }

    @Test func off_asksAboutOlderTransfersInTheAlert_andLeavesThisOneOut() {
        let r = receive(older: true)
        r.history.choose(.all(.disabled), for: r.item.id)
        #expect(r.history.asksInAlert == r.item.id)
        #expect(!r.settings.asksToDeleteHistory)

        r.history.closed(r.item.id)

        #expect(r.history.asksInAlert == nil)
        #expect(r.store.records.count == 1)
        #expect(!r.store.records.contains { $0.id == r.item.id })
    }

    @Test func deletingPastTransfersFromTheAlert_canStillKeepThisOne() {
        let r = receive(older: true)
        r.history.choose(.all(.disabled), for: r.item.id)
        r.history.deletePastTransfers()
        #expect(r.store.records.map(\.id) == [r.item.id])
        #expect(!r.cache.deleted.contains(r.item.id))

        r.history.choose(.all(.month), for: r.item.id)
        r.history.closed(r.item.id)

        #expect(r.store.records.map(\.id) == [r.item.id])
    }

    @Test func off_asksNothingWhenThisWasTheOnlyTransfer() {
        let r = receive()
        r.history.choose(.all(.disabled), for: r.item.id)
        #expect(r.history.asksInAlert == nil)
        #expect(!r.settings.asksToDeleteHistory)
        r.history.closed(r.item.id)
        #expect(r.store.records.isEmpty)
    }

    @Test func turningHistoryOnFromTheAlert_keepsThisTransferToo() {
        let r = receive(whileKeeping: .disabled)
        #expect(r.history.choice(for: r.item.id) == .all(.disabled))
        #expect(r.store.records.isEmpty)
        r.history.choose(.all(.month), for: r.item.id)
        r.history.closed(r.item.id)
        #expect(r.store.records.map(\.id) == [r.item.id])
    }

    @Test func sharedItems_leaveTheAlertOfAnItemNotKept() {
        let (vm, _) = makeVM()
        vm.settings.historyRetention = .month
        let message = TransferMessage(senderName: "🦊 Fox", text: "Hi")
        vm.messageReceived(message)
        vm.receivedHistory.choose(.notThisOne, for: message.id)
        vm.closeWindowsForSharedItems()
        #expect(vm.receivedMessage != nil)

        vm.receivedHistory.choose(.all(.month), for: message.id)
        vm.closeWindowsForSharedItems()
        #expect(vm.receivedMessage == nil)
    }

    // MARK: - peerDiscovered

    @Test func peerDiscovered_selfDeviceID_isIgnored() {
        let (vm, _) = makeVM()
        let self_ = Peer(displayName: "🐟 Me", deviceID: myDeviceID)
        vm.peerDiscovered(self_)
        #expect(vm.discoveredPeers.isEmpty)
    }

    @Test func peerDiscovered_samePeerTwice_addedOnce() {
        let (vm, _) = makeVM()
        let p = peer()
        vm.peerDiscovered(p)
        vm.peerDiscovered(p)
        #expect(vm.discoveredPeers.count == 1)
    }

    @Test func peerDiscovered_renamedDevice_replacesOldName() {
        let (vm, _) = makeVM()
        let device = UUID()
        vm.peerDiscovered(Peer(displayName: "🦊 Cunning Fox", deviceID: device))
        vm.peerDiscovered(Peer(displayName: "🦉 Wise Owl", deviceID: device))
        #expect(vm.discoveredPeers.map(\.displayName) == ["🦉 Wise Owl"])
    }

    @Test func peerDiscovered_connectedDeviceRenamed_staysConnected() {
        let (vm, _) = makeVM()
        let device = UUID()
        let fox = Peer(displayName: "🦊 Cunning Fox", deviceID: device)
        vm.peerDiscovered(fox)
        vm.peerStates[fox] = .connected
        vm.peerDiscovered(Peer(displayName: "🦉 Wise Owl", deviceID: device))
        #expect(vm.connectedPeers.map(\.displayName) == ["🦉 Wise Owl"])
    }

    @Test func peerDiscovered_twoDevicesWithOneName_areBothListed() {
        let (vm, _) = makeVM()
        let first = Peer(displayName: "🦊 Fox", deviceID: UUID()), second = Peer(displayName: "🦊 Fox", deviceID: UUID())
        vm.peerDiscovered(first)
        vm.peerDiscovered(second)
        vm.peerStates[first] = .connected
        #expect(vm.discoveredPeers.count == 2 && vm.connectedPeers == [first])
    }

    // MARK: - sweepAbsentPeers

    @Test func sweepAbsentPeers_dropsIdlePeersTheRescanDoesNotFind() async {
        let (vm, service) = makeVM()
        let nearby = Peer(displayName: "🦊 Nearby", deviceID: UUID())
        let gone = Peer(displayName: "🦉 Gone", deviceID: UUID())
        vm.peerDiscovered(nearby)
        vm.peerDiscovered(gone)
        service.onRefreshDiscovery = { vm.peerDiscovered(nearby) }

        await vm.sweepAbsentPeers(grace: .zero)

        #expect(service.refreshDiscoveryCallCount == 1)
        #expect(vm.discoveredPeers == [nearby])
    }

    @Test func sweepAbsentPeers_keepsConnectedPeers() async {
        let (vm, service) = makeVM()
        let p = Peer(displayName: "🦊 Connected", deviceID: UUID())
        vm.peerDiscovered(p)
        vm.connect(to: p)
        vm.peerConnected(p)
        #expect(vm.peerStates[p] == .connected)

        await vm.sweepAbsentPeers(grace: .zero)

        #expect(service.refreshDiscoveryCallCount == 1)
        #expect(vm.discoveredPeers == [p])
    }

    @Test func sweepAbsentPeers_skipsWhileAnInvitationIsInFlight() async {
        let (vm, service) = makeVM()
        let p = Peer(displayName: "🦊 Invited", deviceID: UUID())
        let gone = Peer(displayName: "🦉 Gone", deviceID: UUID())
        vm.peerDiscovered(p)
        vm.peerDiscovered(gone)
        vm.connect(to: p)
        #expect(vm.peerStates[p] == .connecting)

        await vm.sweepAbsentPeers(grace: .zero)

        #expect(service.refreshDiscoveryCallCount == 0)
        #expect(vm.discoveredPeers.count == 2)
    }

    @Test func peerDiscovered_cancelsDeferredLostPeer() {
        // If a transient lostPeer was deferred (peer was connected), and the peer
        // comes back via foundPeer before the session drops, the deferral is cancelled.
        // A subsequent peerDisconnected must then NOT evict the peer from the grid.
        let (vm, _) = makeVM()
        let p = peer()
        vm.peerDiscovered(p)
        vm.peerStates[p] = .connecting
        vm.peerConnected(p)

        vm.peerLost(p)           // deferred — peer is still connected
        #expect(vm.discoveredPeers.contains(p))

        vm.peerDiscovered(p)     // peer came back → cancel deferral

        vm.peerDisconnected(p)   // session drops; no pending loss → peer stays
        #expect(vm.discoveredPeers.contains(p))
    }

    // MARK: - peerLost

    @Test func peerLost_whileConnected_deferredAndStaysInGrid() {
        let (vm, _) = makeVM()
        let p = peer()
        vm.peerDiscovered(p)
        vm.peerStates[p] = .connecting
        vm.peerConnected(p)

        vm.peerLost(p)

        #expect(vm.discoveredPeers.contains(p), "eviction must be deferred while peer is connected")
    }

    @Test func peerLost_whileConnecting_deferredAndStaysInGrid() {
        let (vm, _) = makeVM()
        let p = peer()
        vm.peerDiscovered(p)
        vm.peerStates[p] = .connecting

        vm.peerLost(p)

        #expect(vm.discoveredPeers.contains(p), "eviction must be deferred while peer is connecting")
    }

    @Test func peerLost_whileIdle_immediatelyEvicted() {
        let (vm, _) = makeVM()
        let p = peer()
        vm.peerDiscovered(p)

        vm.peerLost(p)

        #expect(!vm.discoveredPeers.contains(p))
    }

    // MARK: - peerStates observation

    /// SwiftUI may redraw from inside the change notification, so by then the
    /// new state must already be readable. Otherwise the redraw shows the old
    /// one and nothing corrects it: a connected device stayed "connecting".
    @Test func peerStateChange_isReadableWhenObserversAreNotified() {
        let (vm, _) = makeVM()
        let fish = peer()
        vm.peerStates[fish] = .connecting
        var seen: PeerConnectionState?
        withObservationTracking {
            _ = vm.peerStates
        } onChange: {
            MainActor.assumeIsolated { seen = vm.peerStates[fish] }
        }

        vm.peerConnected(fish)

        #expect(seen == .connected)
    }

    // MARK: - peerDisconnected

    @Test func peerDisconnected_withoutPriorLostPeer_peerRemainsInGrid() {
        // Regression: peerDisconnected must NOT remove the peer from discoveredPeers
        // when the browser never fired lostPeer (the peer is still advertising nearby).
        // Discovery is edge-triggered and won't re-fire foundPeer for a peer it
        // hasn't lost, so removing here would permanently hide the peer's bubble.
        let (vm, _) = makeVM()
        let p = peer()
        vm.peerDiscovered(p)
        vm.peerStates[p] = .connecting
        vm.peerConnected(p)

        vm.peerDisconnected(p)

        #expect(vm.discoveredPeers.contains(p), "peer must stay in grid so the user can reconnect")
    }

    @Test func peerDisconnected_afterDeferredLostPeer_evictsFromGrid() {
        // When both peerLost AND peerDisconnected fire (peer went fully away),
        // the deferred eviction must be flushed so the bubble is removed.
        let (vm, _) = makeVM()
        let p = peer()
        vm.peerDiscovered(p)
        vm.peerStates[p] = .connecting
        vm.peerConnected(p)

        vm.peerLost(p)          // deferred — peer connected at time of loss
        #expect(vm.discoveredPeers.contains(p))

        vm.peerDisconnected(p)  // flush deferred eviction

        #expect(!vm.discoveredPeers.contains(p), "peer must be evicted once session also drops")
    }

    @Test func peerDisconnected_fromConnectedState_showsDisconnectedToast() {
        let (vm, _, toastCenter) = makeVMWithToast()
        let p = peer()
        vm.peerDiscovered(p)
        vm.peerStates[p] = .connecting
        vm.peerConnected(p)

        vm.peerDisconnected(p)

        #expect(toastCenter.shownIDs.contains("disconnectedPeer" as AnyHashable))
    }

    // MARK: - invitationReceived

    @Test func invitationReceived_whenIdle_showsAlert() {
        let (vm, _) = makeVM()
        let p = peer()
        vm.peerDiscovered(p)

        vm.invitationReceived(from: p)

        #expect(vm.pendingInvitationFrom == p)
    }

    @Test func invitationReceived_whenConnecting_declines() {
        let (vm, service) = makeVM()
        let p = peer()
        vm.peerDiscovered(p)
        vm.peerStates[p] = .connecting

        vm.invitationReceived(from: p)

        #expect(service.declineCallCount == 1)
        #expect(vm.pendingInvitationFrom == nil)
    }

    @Test func invitationReceived_whenConnected_declines() {
        let (vm, service) = makeVM()
        let p = peer()
        vm.peerDiscovered(p)
        vm.peerStates[p] = .connecting
        vm.peerConnected(p)

        vm.invitationReceived(from: p)

        #expect(service.declineCallCount == 1)
    }

    @Test func invitationReceived_knownDevice_connectsWithoutAlert() {
        // An older app version sends a plain request even to a known device.
        let p = peer()
        let history = InMemoryConnectionHistoryStore()
        history.record(peer: p)
        let (vm, service) = makeVM(history: history)
        vm.peerDiscovered(p)

        vm.invitationReceived(from: p)

        #expect(service.acceptCallCount == 1)
        #expect(vm.peerStates[p] == .connected)
        #expect(vm.pendingInvitationFrom == nil)
    }

    @Test func invitationReceived_onlyTheNameIsKnown_showsAlert() {
        let history = InMemoryConnectionHistoryStore()
        history.record(peer: peer("🐟 Fish"))
        let (vm, service) = makeVM(history: history)
        let p = Peer(displayName: "🐟 Fish")

        vm.invitationReceived(from: p)

        #expect(service.acceptCallCount == 0)
        #expect(vm.pendingInvitationFrom == p)
    }

    // MARK: - Tapping a known device

    @Test func connect_marksTheRequestOnlyForAKnownDevice() {
        let known = peer("🦊 Fox"), new = peer("🐬 Dolphin")
        let history = InMemoryConnectionHistoryStore()
        history.record(peer: known)
        let (vm, service) = makeVM(history: history)
        vm.peerDiscovered(known)
        vm.peerDiscovered(new)

        vm.connect(to: known)
        vm.connect(to: new)

        #expect(service.connectCalls.map(\.isReconnect) == [true, false])
    }

    @Test func connect_insistsOnTheKeyTheDeviceHadBefore() {
        let known = peer("🦊 Fox")
        let history = InMemoryConnectionHistoryStore()
        history.record(peer: known)
        let (vm, service) = makeVM(history: history)
        vm.peerDiscovered(Peer(displayName: "🦊 Fox", deviceID: known.deviceID))
        vm.connect(to: Peer(displayName: "🦊 Fox", deviceID: known.deviceID))
        #expect(service.connectCalls.first?.isReconnect == true)
    }

    @Test func aKnownIDWithAnotherKey_hasToAsk() {
        let known = peer("🦊 Fox")
        let history = InMemoryConnectionHistoryStore()
        history.record(peer: known)
        let (vm, service) = makeVM(history: history)
        let impostor = Peer(displayName: "🦊 Fox", deviceID: known.deviceID, keyFingerprint: "other")
        vm.reconnectInvitationReceived(from: impostor)
        #expect(service.acceptCallCount == 0 && vm.pendingInvitationFrom == impostor)
    }

    @Test(arguments: [true, false])
    func autoConnect_doesNotAnswerForTheUser(asksFirst: Bool) async {
        let known = peer("🦊 Fox"), other = peer("🦉 Owl")
        let history = InMemoryConnectionHistoryStore()
        history.record(peer: known)
        history.record(peer: other)
        let (vm, service) = makeVM(history: history)
        let impostor = Peer(displayName: "🦊 Fox", deviceID: known.deviceID, keyFingerprint: "other")
        vm.handleForeground()   // this device would ask by itself
        if asksFirst { vm.reconnectInvitationReceived(from: impostor) }
        vm.peerDiscovered(Peer(displayName: "🦊 Fox", deviceID: known.deviceID))
        if !asksFirst { vm.reconnectInvitationReceived(from: impostor) }
        // Found later, so once this one is connected to, the first one's turn is over.
        await Task.yield()
        vm.peerDiscovered(other)
        #expect(await waitUntil { service.connectCalls.contains { $0.peer == other } })
        #expect(service.connectCalls.map(\.peer) == [other] && service.acceptCallCount == 0)
        #expect(vm.pendingInvitationFrom == impostor)
    }

    /// Listed under a temporary ID until it proves its key.
    @Test func aStrangerThatIsIdentified_keepsItsPlaceAndState() {
        let (vm, _) = makeVM()
        let before = peer("🐬 Dolphin"), stranger = peer("🦊 Fox"), after = peer("🦉 Owl")
        let known = Peer(displayName: "🦊 Fox", deviceID: UUID())
        for peer in [before, stranger, after] { vm.peerDiscovered(peer) }
        vm.connect(to: stranger)
        vm.peerIdentified(stranger, as: known)
        #expect(vm.discoveredPeers == [before, known, after])
        #expect(vm.peerStates[known] == .connecting && vm.peerStates[stranger] == nil)
        #expect(vm.placeID(of: known) == stranger.id, "it doesn't blink")
        vm.peerConnected(Peer(displayName: "🦊 Fox", deviceID: known.deviceID, keyFingerprint: "key"))
        #expect(vm.peerStates[known] == .connected)
    }

    @Test func aStrangerThatWasDisconnectedByHand_staysSoUnderItsRealID() async {
        let stranger = peer("🦊 Fox"), known = Peer(displayName: "🦊 Fox", deviceID: UUID(), keyFingerprint: "key")
        let history = InMemoryConnectionHistoryStore()
        history.record(peer: known)
        let (vm, service) = makeVM(history: history)
        vm.handleForeground()
        vm.peerDiscovered(stranger)
        vm.connect(to: stranger)
        vm.cancelConnect(to: stranger)
        vm.peerIdentified(stranger, as: known)
        vm.peerDiscovered(known)
        for _ in 0..<20 { await Task.yield() }
        #expect(service.connectCalls.count == 1)
    }

    @Test func connect_toAKnownDevice_showsNoToast() {
        let p = peer()
        let history = InMemoryConnectionHistoryStore()
        history.record(peer: p)
        let (vm, _, toasts) = makeVMWithToast(history: history)
        vm.peerDiscovered(p)

        vm.connect(to: p)
        vm.peerConnected(p)

        #expect(vm.peerStates[p] == .connected)
        #expect(toasts.shownIDs.isEmpty)
    }

    // MARK: - Cancelling a request

    @Test func cancelConnect_whileWaiting_returnsToIdleAndTellsThePeer() {
        let (vm, service) = makeVM()
        let p = peer()
        vm.peerDiscovered(p)
        vm.connect(to: p)

        vm.cancelConnect(to: p)

        #expect(vm.peerStates[p] == .idle)
        #expect(service.cancelCalls == [p])
        // The bubble works again straight away.
        vm.connect(to: p)
        #expect(vm.peerStates[p] == .connecting)
    }

    @Test func cancelConnect_onceConnected_doesNothing() {
        let (vm, service) = makeVM()
        let p = peer()
        vm.peerDiscovered(p)
        vm.connect(to: p)
        vm.peerConnected(p)

        vm.cancelConnect(to: p)

        #expect(vm.peerStates[p] == .connected)
        #expect(service.cancelCalls.isEmpty)
    }

    @Test func cancelConnect_thenALateAnswer_staysDisconnected() {
        let (vm, _) = makeVM()
        let p = peer()
        vm.peerDiscovered(p)
        vm.connect(to: p)
        vm.cancelConnect(to: p)

        vm.peerConnected(p)

        #expect(vm.peerStates[p] == .idle)
    }

    @Test func cancelConnect_afterThePeerLeft_removesIt() {
        let (vm, _) = makeVM()
        let p = peer()
        vm.peerDiscovered(p)
        vm.connect(to: p)
        vm.peerLost(p)
        #expect(vm.discoveredPeers == [p])

        vm.cancelConnect(to: p)

        #expect(vm.discoveredPeers.isEmpty)
    }

    @Test func invitationCancelled_closesTheAlertAndSaysSo() async {
        let (vm, service, toasts) = makeVMWithToast()
        let p = peer()
        vm.peerDiscovered(p)
        vm.invitationReceived(from: p)

        vm.invitationCancelled(by: p)

        #expect(vm.pendingInvitationFrom == nil)
        #expect(toasts.shownIDs == ["cancelledRequest"])
        #expect(service.acceptCallCount == 0)
        // The next request from the same device prompts again.
        vm.invitationReceived(from: p)
        #expect(await waitUntil { vm.pendingInvitationFrom == p })
    }

    /// A tap meant for the first device must not let the second one in.
    @Test func aSecondRequest_waitsForItsTurn() async {
        let (vm, service, toasts) = makeVMWithToast()
        let first = peer("🦊 Fox"), second = peer("🐬 Dolphin")
        vm.invitationReceived(from: first)
        vm.invitationReceived(from: second)
        #expect(vm.pendingInvitationFrom == first)

        vm.acceptInvitation()
        #expect(vm.peerStates[first] == .connected && vm.peerStates[second] == nil)
        #expect(vm.pendingInvitationFrom == nil, "a second tap hits nothing")
        #expect(await waitUntil { vm.pendingInvitationFrom == second })
        #expect(service.acceptCallCount == 1)
        #expect(toasts.shownIDs.isEmpty)
    }

    @Test func aWaitingRequestThatIsWithdrawn_isNeverShown() async {
        let (vm, _, toasts) = makeVMWithToast()
        let first = peer("🦊 Fox"), second = peer("🐬 Dolphin"), third = peer("🦉 Owl")
        vm.invitationReceived(from: first)
        vm.invitationReceived(from: second)
        vm.invitationReceived(from: third)
        vm.invitationCancelled(by: second)
        #expect(vm.pendingInvitationFrom == first)
        #expect(toasts.shownIDs.isEmpty)

        vm.declineInvitation()
        #expect(await waitUntil { vm.pendingInvitationFrom != nil })
        #expect(vm.pendingInvitationFrom == third)
    }

    /// Of a double tap, the second may come after the next request.
    @Test func aRequestRightAfterAnAnswer_waitsToo() async {
        let (vm, service, _) = makeVMWithToast()
        let first = peer("🦊 Fox"), second = peer("🐬 Dolphin")
        vm.invitationReceived(from: first)
        vm.acceptInvitation()
        vm.invitationReceived(from: second)
        #expect(vm.pendingInvitationFrom == nil)
        vm.acceptInvitation()
        #expect(service.acceptCallCount == 1)
        #expect(await waitUntil { vm.pendingInvitationFrom == second })
    }

    /// The person may just not be there.
    @Test func requestsNobodyAnswered_areNoRefusals() async {
        let (vm, _, _) = makeVMWithToast()
        let fox = peer("🦊 Fox")
        for _ in 0..<4 {
            vm.invitationReceived(from: fox)
            #expect(await waitUntil { vm.pendingInvitationFrom == fox })
            await vm.requestRanOut(fox)
            vm.invitationCancelled(by: fox)
        }
    }

    @Test func aDeviceThatKeepsAsking_isRefusedWithoutAPrompt() async {
        let (vm, service, _) = makeVMWithToast()
        let fox = peer("🦊 Fox")
        for _ in 0..<3 {
            vm.invitationReceived(from: fox)
            #expect(await waitUntil { vm.pendingInvitationFrom == fox })
            vm.declineInvitation()
        }
        #expect(service.declineCallCount == 3)
        vm.invitationReceived(from: fox)
        #expect(vm.pendingInvitationFrom == nil && service.declineCallCount == 4)
        // Others can still ask.
        vm.invitationReceived(from: Peer(displayName: "🦉 Owl", deviceID: UUID(), keyFingerprint: "another key"))
        #expect(await waitUntil { vm.pendingInvitationFrom?.displayName == "🦉 Owl" })
    }

    // MARK: - reconnectInvitationReceived

    @Test func reconnectInvitationReceived_knownPeer_autoAcceptsWithoutAlert() {
        let history = InMemoryConnectionHistoryStore()
        let peerID = UUID()
        history.record(ConnectionRecord(deviceID: peerID, displayName: "🐟 Fish", lastConnected: .now, keyFingerprint: "key"))
        let (vm, service) = makeVM(history: history)
        let p = Peer(displayName: "🐟 Fish", deviceID: peerID, keyFingerprint: "key")
        vm.peerDiscovered(p)

        vm.reconnectInvitationReceived(from: p)

        #expect(service.acceptCallCount == 1)
        #expect(vm.peerStates[p] == .connected)
        #expect(vm.pendingInvitationFrom == nil)
    }

    @Test func reconnectInvitationReceived_whenConnecting_declines() {
        let (vm, service) = makeVM()
        let p = peer()
        vm.peerDiscovered(p)
        vm.peerStates[p] = .connecting

        vm.reconnectInvitationReceived(from: p)

        #expect(service.declineCallCount == 1)
    }

    @Test func reconnectInvitationReceived_whenConnected_declines() {
        let (vm, service) = makeVM()
        let p = peer()
        vm.peerDiscovered(p)
        vm.peerStates[p] = .connecting
        vm.peerConnected(p)

        vm.reconnectInvitationReceived(from: p)

        #expect(service.declineCallCount == 1)
    }

    @Test func reconnectInvitationReceived_unknownPeer_fallsBackToManualAlert() {
        let (vm, _) = makeVM()   // empty history
        let p = peer()
        vm.peerDiscovered(p)

        vm.reconnectInvitationReceived(from: p)

        #expect(vm.pendingInvitationFrom == p)
    }

    @Test func reconnectInvitationReceived_recentlyLaunched_showsConnectionsRestoredToast() {
        let history = InMemoryConnectionHistoryStore()
        let peerID = UUID()
        history.record(ConnectionRecord(deviceID: peerID, displayName: "🐟 Fish", lastConnected: .now, keyFingerprint: "key"))
        let (vm, _, toastCenter) = makeVMWithToast(history: history)
        let p = Peer(displayName: "🐟 Fish", deviceID: peerID, keyFingerprint: "key")

        vm.start()               // sets isRecentlyLaunched = true for 10 s
        vm.peerDiscovered(p)
        vm.reconnectInvitationReceived(from: p)

        #expect(toastCenter.shownIDs == ["connectionsRestored" as AnyHashable])
    }

    @Test func reconnectInvitationReceived_notRecentlyLaunched_showsReconnectedPeerToast() {
        let history = InMemoryConnectionHistoryStore()
        let peerID = UUID()
        history.record(ConnectionRecord(deviceID: peerID, displayName: "🐟 Fish", lastConnected: .now, keyFingerprint: "key"))
        let (vm, _, toastCenter) = makeVMWithToast(history: history)
        let p = Peer(displayName: "🐟 Fish", deviceID: peerID, keyFingerprint: "key")

        // Do NOT call start() → isRecentlyLaunched remains false
        vm.peerDiscovered(p)
        vm.reconnectInvitationReceived(from: p)

        #expect(toastCenter.shownIDs == ["reconnectedPeer" as AnyHashable])
    }

    // MARK: - handleBackground

    @Test func handleBackground_clearsDiscoveryState() {
        let (vm, _) = makeVM()
        let p = peer()
        vm.peerDiscovered(p)
        vm.peerStates[p] = .connecting

        vm.handleBackground()

        #expect(vm.discoveredPeers.isEmpty)
        #expect(vm.peerStates.isEmpty)
    }

    @Test func handleBackground_stopsService() {
        let (vm, service) = makeVM()
        vm.handleBackground()
        #expect(service.stopCallCount == 1)
    }

    @Test func handleBackground_clearsPendingInvitation() {
        let (vm, _) = makeVM()
        let p = peer()
        vm.peerDiscovered(p)
        vm.invitationReceived(from: p)
        #expect(vm.pendingInvitationFrom != nil)

        vm.handleBackground()

        #expect(vm.pendingInvitationFrom == nil)
    }

    // MARK: - sendText

    @Test func sendText_multipleConnectedPeers_createsSingleRecordWithAllPeers() {
        let (vm, service) = makeVM()
        let p1 = peer("🐟 Fish")
        let p2 = peer("🦊 Fox")
        vm.peerStates[p1] = .connected
        vm.peerStates[p2] = .connected

        vm.sendText("Hello there!")

        #expect(vm.transferHistory.count == 1, "sending to multiple peers must create one history entry, not one per peer")
        #expect(vm.transferHistory.first?.peers.count == 2)
        #expect(service.sendTextCalls.count == 2, "the message must still be sent to every connected peer individually")
    }

    @Test func sendText_singleConnectedPeer_createsRecordWithThatPeer() {
        let (vm, _) = makeVM()
        let p = peer("🐟 Fish")
        vm.peerStates[p] = .connected

        vm.sendText("Hello there!")

        #expect(vm.transferHistory.count == 1)
        #expect(vm.transferHistory.first?.peers == [p])
    }

    @Test func aMessageFromTheHistoryIsSentToEveryConnectedDevice() {
        let (vm, service) = makeVM()
        let p = peer()
        let q = peer("🦉 Owl")
        vm.peerStates = [p: .connected, q: .connected]

        vm.resendFromHistory(TransferRecord(peers: [p], direction: .received, type: .text, detail: "Dinner at 8?"))

        #expect(service.sendTextCalls.map(\.text) == ["Dinner at 8?", "Dinner at 8?"])
        #expect(Set(service.sendTextCalls.map(\.peer)) == [p, q])
    }

    @Test func sendText_noConnectedPeers_addsNoRecord() {
        let (vm, _) = makeVM()

        vm.sendText("Hello there!")

        #expect(vm.transferHistory.isEmpty)
    }

    @Test func sendText_blankText_addsNoRecord() {
        let (vm, _) = makeVM()
        vm.peerStates[peer()] = .connected

        vm.sendText("   ")

        #expect(vm.transferHistory.isEmpty)
    }

    // MARK: - Keepalive (5 s ping interval, 15 s disconnect threshold)

    @Test func checkKeepalive_freshPong_sendsPing() {
        let (vm, service) = makeVM()
        let p = peer()
        vm.peerDiscovered(p)
        vm.peerStates[p] = .connecting
        vm.peerConnected(p)          // records lastPongReceived[p.id] = .now
        let T0 = Date.now

        vm.checkKeepalive(now: T0.addingTimeInterval(5))

        #expect(service.pingCalls.contains(p))
        #expect(service.disconnectCalls.isEmpty)
    }

    @Test func checkKeepalive_stalePong_disconnects() {
        let (vm, service) = makeVM()
        let p = peer()
        vm.peerDiscovered(p)
        vm.peerStates[p] = .connecting
        vm.peerConnected(p)          // records lastPongReceived[p.id] = .now
        let T0 = Date.now

        vm.checkKeepalive(now: T0.addingTimeInterval(16))   // exceeds 15 s threshold

        #expect(service.disconnectCalls.contains(p))
        #expect(service.pingCalls.isEmpty)
    }

    // MARK: - Transfer-aware disconnect deferral

    @Test func peerDisconnected_duringIncomingTransfer_staysConnectedWithoutToast() {
        let (vm, _, toastCenter) = makeVMWithToast()
        let p = peer()
        vm.peerDiscovered(p)
        vm.peerStates[p] = .connecting
        vm.peerConnected(p)

        // A large upload is arriving from this peer when its connection
        // drops (sender backgrounded and suspended; upload continues).
        vm.mediaTransferStarted(transferID: "t1", totalCount: 3, from: p)
        vm.peerDisconnected(p)

        #expect(vm.peerStates[p] == .connected, "peer must stay connected while their transfer runs")
        #expect(!toastCenter.shownIDs.contains("disconnectedPeer"))
    }

    @Test func deferredDisconnect_appliesOnceTransferCompletes() {
        let (vm, _, toastCenter) = makeVMWithToast()
        let p = peer()
        vm.peerDiscovered(p)
        vm.peerStates[p] = .connecting
        vm.peerConnected(p)

        vm.mediaTransferStarted(transferID: "t1", totalCount: 3, from: p)
        vm.peerDisconnected(p)
        #expect(vm.peerStates[p] == .connected)

        // Transfer finishes → the deferred disconnect is applied normally.
        vm.receivingMediaTransfers = []
        vm.flushPendingDisconnects()

        #expect(vm.peerStates[p] != .connected)
        #expect(toastCenter.shownIDs.contains("disconnectedPeer"))
    }

    // MARK: - Connections that end during a transfer

    /// Connected to `p`, who is sending something.
    private func makeVMWhileReceiving(from p: Peer, history: InMemoryConnectionHistoryStore = .init()) -> (SearchViewModel, SpyNearbyService, SpyToastCenter) {
        let (vm, service, toastCenter) = makeVMWithToast(history: history)
        service.keepsPartialTransfers = true
        vm.peerDiscovered(p)
        vm.peerStates[p] = .connecting
        vm.peerConnected(p)
        vm.fileTransferStarted(transferID: "t1", totalCount: 1, from: p)
        return (vm, service, toastCenter)
    }

    @Test func aGoodbyeDuringATransfer_showsAtOnce() {
        let p = peer()
        let (vm, _, toastCenter) = makeVMWhileReceiving(from: p)
        vm.peerSaidGoodbye(p)
        vm.peerDisconnected(p)
        #expect(vm.peerStates[p] == .idle)
        #expect(vm.receivingFileTransfers.isEmpty)
        #expect(toastCenter.shownIDs.contains("disconnectedPeer"))
    }

    @Test func aDeviceThatComesBackDuringATransfer_isLetInAgain() {
        let p = Peer(displayName: "🦊 Fox", deviceID: UUID(), keyFingerprint: "key")
        let history = InMemoryConnectionHistoryStore()
        history.record(peer: p)
        let (vm, service, _) = makeVMWhileReceiving(from: p, history: history)
        vm.peerDisconnected(p)   // closed without a goodbye, so still shown as connected
        #expect(vm.peerStates[p] == .connected)

        vm.reconnectInvitationReceived(from: p)
        #expect(service.acceptCallCount == 1)
        #expect(service.declineCallCount == 0)
        #expect(vm.peerStates[p] == .connected)
        vm.flushPendingDisconnects()
        #expect(vm.peerStates[p] == .connected, "the old connection's end doesn't end the new one")
    }

    @Test func aSenderThatIsGone_isNotShownAsConnectedForLong() {
        let p = peer()
        let (vm, _, _) = makeVMWhileReceiving(from: p)
        vm.peerDisconnected(p)
        let start = Date.now
        vm.checkKeepalive(now: start)
        vm.checkKeepalive(now: start.addingTimeInterval(SearchViewModel.receiveStallTimeoutWithoutConnection + 1))
        #expect(vm.peerStates[p] == .idle)
        #expect(vm.receivingFileTransfers.isEmpty)
    }

    @Test func disconnectingDuringATransfer_asksFirst() {
        let p = peer()
        let (vm, service, _) = makeVMWhileReceiving(from: p)
        vm.askToDisconnect(from: [p])
        #expect(vm.disconnectQuestion == [p])
        #expect(service.disconnectCalls.isEmpty)

        vm.answerDisconnectQuestion(false)
        #expect(vm.disconnectQuestion == nil)
        #expect(vm.peerStates[p] == .connected)

        vm.askToDisconnect(from: [p])
        vm.answerDisconnectQuestion(true)
        #expect(service.disconnectCalls == [p])
        #expect(vm.peerStates[p] == .idle)
    }

    @Test func disconnectingWithoutATransfer_doesNotAsk() {
        let p = peer()
        let (vm, service, _) = makeVMWhileReceiving(from: p)
        vm.receivingFileTransfers = []
        vm.askToDisconnect(from: [p])
        #expect(vm.disconnectQuestion == nil)
        #expect(service.disconnectCalls == [p])
    }

    @Test func theQuestionGoesAway_whenTheOtherSideDisconnects() {
        let p = peer()
        let (vm, _, _) = makeVMWhileReceiving(from: p)
        vm.askToDisconnect(from: [p])
        vm.peerSaidGoodbye(p)
        vm.peerDisconnected(p)
        #expect(vm.disconnectQuestion == nil)
    }

    @Test(arguments: [PeerCompatibility.needsUpdateHere, .needsUpdateThere])
    func aVersionThatDoesntFit_isSaid_andNotTriedAgainByItself(_ compatibility: PeerCompatibility) async throws {
        let p = Peer(displayName: "🦊 Fox", deviceID: UUID(), keyFingerprint: "key")
        let history = InMemoryConnectionHistoryStore()
        history.record(peer: p)
        let (vm, service, toastCenter) = makeVMWithToast(history: history)
        vm.handleForeground()   // this device would ask by itself
        vm.peerIncompatible(p, compatibility)
        #expect(toastCenter.shownIDs == ["incompatible"])
        #expect(vm.pendingInvitationFrom == nil)
        vm.peerDiscovered(p)
        try await Task.sleep(for: .seconds(1))
        #expect(service.connectCalls.isEmpty)

        vm.connect(to: p)
        #expect(service.connectCalls.count == 1, "but when the user says so")
        vm.peerIncompatible(p, compatibility)
        vm.peerDisconnected(p)
        #expect(vm.peerStates[p] == .rejected)
        #expect(toastCenter.shownIDs == ["incompatible", "incompatible"])
    }

    /// The rescan reports everyone nearby again, also who just disconnected.
    @Test func aDeviceThatSaidGoodbye_isNotConnectedAgainByTheRescan() async throws {
        let p = Peer(displayName: "🦊 Fox", deviceID: UUID(), keyFingerprint: "key")
        let history = InMemoryConnectionHistoryStore()
        history.record(peer: p)
        let (vm, service, _) = makeVMWhileReceiving(from: p, history: history)
        vm.handleForeground()   // this device would ask by itself
        vm.peerStates[p] = .connected
        vm.peerSaidGoodbye(p)
        vm.peerDisconnected(p)
        vm.peerDiscovered(p)
        try await Task.sleep(for: .seconds(1))
        #expect(service.connectCalls.isEmpty)

        vm.peerLost(p)
        vm.peerDiscovered(p)
        #expect(await waitUntil { !service.connectCalls.isEmpty }, "but once it was away and came back")
    }

    // MARK: - Trusted devices (switched off)

    @Test(.enabled(if: !TransferFeatureFlags.trustedDevices))
    func askedToCompareCodes_declinesWithoutShowingAnything() {
        let p = Peer(displayName: "🦊 Fox", deviceID: UUID(), keyFingerprint: "key")
        let history = InMemoryConnectionHistoryStore()
        history.record(peer: p)
        #expect(history.trust(p))
        let (vm, service, _) = makeVMWhileReceiving(from: p, history: history)
        #expect(!vm.devices.isTrusted(p) && !vm.canTrust(p))
        vm.keysCompared(with: p, code: "123456")
        #expect(vm.devices.trust.request == nil)
        #expect(service.comparisonAnswers == [false])
    }

    // MARK: - Abandoned incoming transfers

    @Test func transferAbandoned_dropsThePartialBatchAndAppliesDeferredDisconnect() throws {
        let (vm, _, toastCenter) = makeVMWithToast()
        let p = peer()
        vm.peerDiscovered(p)
        vm.peerStates[p] = .connecting
        vm.peerConnected(p)

        let received = FileManager.default.temporaryDirectory.appendingPathComponent("abandon_\(UUID().uuidString).jpg")
        try Data([1]).write(to: received)
        vm.mediaTransferStarted(transferID: "t1", totalCount: 3, from: p)
        vm.mediaItemReceived(transferID: "t1", index: 0, totalCount: 3, at: received, kind: .regular, fileName: "a", from: p)
        vm.peerDisconnected(p)   // deferred while the transfer runs

        vm.transferAbandoned(transferID: "t1", from: p)

        #expect(vm.receivingMediaTransfer == nil)
        #expect(!FileManager.default.fileExists(atPath: received.path), "the partial item is deleted")
        #expect(toastCenter.shownIDs.contains("transferAbandoned"))
        #expect(vm.peerStates[p] != .connected, "the deferred disconnect applies once nothing is arriving")
    }

    @Test func itemsOfAnAbandonedTransfer_arrivingLate_areIgnored() throws {
        let (vm, _) = makeVM()
        let p = peer()
        vm.transferAbandoned(transferID: "t1", from: p)

        let late = FileManager.default.temporaryDirectory.appendingPathComponent("late_\(UUID().uuidString).pdf")
        try Data([1]).write(to: late)
        vm.fileTransferStarted(transferID: "t1", totalCount: 1, from: p)
        vm.fileItemReceived(transferID: "t1", index: 0, totalCount: 1, at: late, name: "a.pdf", from: p)

        #expect(vm.receivingFileTransfer == nil)
        #expect(vm.receivedFiles == nil, "a batch the sender gave up on is never shown")
        #expect(!FileManager.default.fileExists(atPath: late.path))
    }

    @Test func transferAbandoned_forAnotherTransfer_leavesTheCurrentOneAlone() {
        let (vm, _, toastCenter) = makeVMWithToast()
        let p = peer()
        vm.mediaTransferStarted(transferID: "t1", totalCount: 3, from: p)

        vm.transferAbandoned(transferID: "other", from: p)

        #expect(vm.receivingMediaTransfer?.id == "t1")
        #expect(!toastCenter.shownIDs.contains("transferAbandoned"))
    }

    @Test func stalledIncomingTransfer_isDroppedAfterTheTimeout() {
        let (vm, _, toastCenter) = makeVMWithToast()
        let p = peer()
        vm.fileTransferStarted(transferID: "t1", totalCount: 2, from: p)
        let t0 = Date.now

        vm.dropStalledReception(now: t0.addingTimeInterval(SearchViewModel.receiveStallTimeout - 5))
        #expect(vm.receivingFileTransfer != nil, "the sender may still be retrying")

        vm.dropStalledReception(now: t0.addingTimeInterval(SearchViewModel.receiveStallTimeout + 5))
        #expect(vm.receivingFileTransfer == nil)
        #expect(toastCenter.shownIDs.contains("transferAbandoned"))
    }

    @Test func aDeviceWithTheSameName_doesNotCutTheOthersTransferShort() {
        let one = peer("🦊 Fox"), other = peer("🦊 Fox")
        let (vm, _, _) = makeVMWhileReceiving(from: other)
        vm.peerDiscovered(one)
        vm.peerStates[one] = .connecting
        vm.peerConnected(one)
        vm.fileTransferStarted(transferID: "t2", totalCount: 1, from: one)
        vm.peerDisconnected(one)   // no goodbye: it may still come back
        #expect(vm.peerStates == [one: .connected, other: .connected])

        vm.dropStalledReception(now: .now.addingTimeInterval(SearchViewModel.receiveStallTimeoutWithoutConnection + 5))
        #expect(vm.receivingFileTransfers.map(\.id) == ["t1"])
        #expect(vm.peerStates == [one: .idle, other: .connected])
    }

    /// Nothing is lost when the service keeps what arrived, so nothing says so either.
    @Test func stalledIncomingTransfer_thatCanGoOn_isOnlySetAside() throws {
        let (vm, service, toastCenter) = makeVMWithToast()
        let p = peer()
        service.keepsPartialTransfers = true
        let first = FileManager.default.temporaryDirectory.appendingPathComponent("aside_\(UUID().uuidString).pdf")
        try Data([1]).write(to: first)
        vm.fileItemReceived(transferID: "t1", index: 0, totalCount: 2, at: first, name: "a.pdf", from: p)
        vm.dropStalledReception(now: .now.addingTimeInterval(SearchViewModel.receiveStallTimeout + 5))
        #expect(vm.receivingFileTransfer == nil)
        #expect(toastCenter.shownIDs.contains("transferPaused"))
        #expect(!toastCenter.shownIDs.contains("transferAbandoned"))

        // The service brings the earlier item along when the rest arrives.
        vm.fileTransferStarted(transferID: "t1", totalCount: 2, from: p)
        vm.fileItemReceived(transferID: "t1", index: 0, totalCount: 2, at: first, name: "a.pdf", from: p)
        vm.fileItemReceived(transferID: "t1", index: 1, totalCount: 2, at: first, name: "b.pdf", from: p)
        #expect(vm.receivingFileTransfer?.isComplete == true)
    }

    // MARK: - Several transfers at once

    @Test func transfersArrivingTogether_areKeptApart() {
        let (vm, _) = makeVM()
        let p = peer()
        let url = URL.temporaryDirectory.appending(path: "x.pdf")
        vm.fileTransferStarted(transferID: "t1", totalCount: 2, from: p)
        vm.fileTransferStarted(transferID: "t2", totalCount: 3, from: p)
        vm.fileItemReceived(transferID: "t1", index: 0, totalCount: 2, at: url, name: "a", from: p)
        vm.fileItemReceived(transferID: "t2", index: 0, totalCount: 3, at: url, name: "b", from: p)
        vm.fileItemReceived(transferID: "t1", index: 1, totalCount: 2, at: url, name: "c", from: p)
        #expect(vm.receivingFileTransfers.map(\.receivedCount) == [2, 1])
        #expect(vm.receivingProgress?.receivedCount == 3)
        #expect(vm.receivingProgress?.totalCount == 5)
        #expect(vm.receivingProgress?.senderName == p.displayName)
    }

    @Test func aSecondTransfer_waitsForTheFirstAlertToClose() async {
        let (vm, _) = makeVM()
        let p = peer()
        let url = URL.temporaryDirectory.appending(path: "x.pdf")
        vm.fileItemReceived(transferID: "t1", index: 0, totalCount: 1, at: url, name: "first.pdf", from: p)
        vm.fileItemReceived(transferID: "t2", index: 0, totalCount: 1, at: url, name: "second.pdf", from: p)
        #expect(await waitUntil { vm.receivedFiles != nil && vm.receivingFileTransfers.isEmpty })
        let first = vm.receivedFiles?.files.first?.name
        vm.receivedFiles = nil
        #expect(await waitUntil { vm.receivedFiles != nil })
        #expect(Set([first, vm.receivedFiles?.files.first?.name]) == ["first.pdf", "second.pdf"])
    }

    @Test func oneLargeItem_showsHowMuchHasArrived() {
        let (vm, _) = makeVM()
        vm.itemProgressed(transferID: "t1", itemKey: "t1/0/regular", fraction: 0.2)
        #expect(vm.receivingProgress == nil, "not announced yet")
        vm.fileTransferStarted(transferID: "t1", totalCount: 1, from: peer())
        vm.itemProgressed(transferID: "t1", itemKey: "t1/0/regular", fraction: 0.43)
        #expect(vm.receivingProgress?.percent == 43)
    }

    @Test func incomingTransfer_withBytesArriving_isNotDropped() {
        let (vm, service) = makeVM()
        vm.mediaTransferStarted(transferID: "t1", totalCount: 1, from: peer())
        service.isReceiving = true   // one large item still uploading
        let t0 = Date.now

        vm.dropStalledReception(now: t0.addingTimeInterval(SearchViewModel.receiveStallTimeout + 5))
        vm.dropStalledReception(now: t0.addingTimeInterval(SearchViewModel.receiveStallTimeout * 2))
        #expect(vm.receivingMediaTransfer != nil)

        // Bytes stop arriving: the clock starts from the last tick that saw them.
        service.isReceiving = false
        vm.dropStalledReception(now: t0.addingTimeInterval(SearchViewModel.receiveStallTimeout * 3 + 1))
        #expect(vm.receivingMediaTransfer == nil)
    }

    @Test func checkKeepalive_stalePongDuringTransfer_doesNotDisconnect() {
        let (vm, service) = makeVM()
        let p = peer()
        vm.peerDiscovered(p)
        vm.peerStates[p] = .connecting
        vm.peerConnected(p)          // records lastPongReceived[p.id] = .now
        let T0 = Date.now

        vm.mediaTransferStarted(transferID: "t1", totalCount: 3, from: p)
        vm.checkKeepalive(now: T0.addingTimeInterval(16))   // stale, but transfer active

        #expect(service.disconnectCalls.isEmpty, "stale pongs are expected while the peer's upload continues")
        #expect(service.pingCalls.contains(p))

        // Transfer done → policing resumes on the next tick.
        vm.receivingMediaTransfers = []
        vm.checkKeepalive(now: T0.addingTimeInterval(17))
        #expect(service.disconnectCalls.contains(p))
    }

    @Test func checkKeepalive_flushesDeferredDisconnect_afterTransferEnds() {
        let (vm, _) = makeVM()
        let p = peer()
        vm.peerDiscovered(p)
        vm.peerStates[p] = .connecting
        vm.peerConnected(p)

        vm.mediaTransferStarted(transferID: "t1", totalCount: 3, from: p)
        vm.peerDisconnected(p)
        vm.receivingMediaTransfers = []

        vm.checkKeepalive(now: .now)

        #expect(vm.peerStates[p] != .connected, "keepalive tick must flush the deferred disconnect")
    }

    @Test func checkKeepalive_noConnectedPeers_noop() {
        let (vm, service) = makeVM()

        vm.checkKeepalive(now: .now)

        #expect(service.pingCalls.isEmpty)
        #expect(service.disconnectCalls.isEmpty)
    }
}

/// Holds the latest share, without files.
private final class FakeShareInbox: ShareHandoffInboxGate {
    private var manifest: ShareHandoffManifest?

    func share(for recipient: ShareRecipient? = nil) {
        manifest = ShareHandoffManifest(id: UUID(), createdAt: .now, items: [.text("Hi")], recipient: recipient)
    }

    func entries() -> [ShareHandoffEntry] {
        manifest.map { [ShareHandoffEntry(id: $0.id, manifest: $0, modifiedAt: $0.createdAt)] } ?? []
    }
    func folderURL(for id: UUID) -> URL? { URL(fileURLWithPath: "/tmp") }
    func claim(_ id: UUID) throws -> URL { URL(fileURLWithPath: "/tmp") }
    func remove(_ id: UUID) {}
    func claimedEntries() -> [ShareHandoffEntry] { [] }
    func removeClaimed(_ id: UUID) {}
}
