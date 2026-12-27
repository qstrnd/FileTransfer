@testable import CoreNetworking
@testable import CoreUI
@testable import DataExchange
@testable import Domain
@testable import FileTransfer
import Foundation
@testable import Storage
import SwiftUI
import Testing
@testable import TransferFeature

/// Browser visitors on the Search screen: shown and sent to like devices.
@MainActor
struct BrowserVisitorTests {

    private final class Gate: BrowserAccessGate {
        weak var events: (any BrowserAccessEvents)?
        var status: BrowserAccessStatus = .off
        var visitors: [BrowserVisitor] = []
        var upload: BrowserUpload?
        var scope: BrowserPageScope = .sharedOnly
        var staysOnUnused = false
        var texts: [String] = []
        var shared: [(files: [BrowserUploadedFile], asPhotos: Bool)] = []
        var yielded: [String] = []
        var isResumed = false

        func turnOn() { status = .noNetwork }
        func turnOff() { status = .off }
        func remove(_ visitor: BrowserVisitor) {
            visitors.removeAll { $0 == visitor }
            events?.visitorLeft(visitor)
        }
        func yieldName(_ name: String) { yielded.append(name) }
        func refreshAddress() {}
        func resume(hostName: String) { isResumed = true }
        func suspend() { isResumed = false }
        func share(text: String, with visitor: BrowserVisitor) { texts.append(text) }
        func share(
            _ files: [BrowserUploadedFile], asPhotos: Bool, with visitor: BrowserVisitor,
            onCompleted: @escaping @MainActor (Result<Void, TransferSendError>) -> Void
        ) -> [Progress] {
            shared.append((files, asPhotos))
            return files.map { _ in Progress(totalUnitCount: 1) }
        }
    }

    private final class Nearby: NearbySessionService {
        var delegate: (any NearbySessionServiceDelegate)?
        var texts: [Peer] = []
        func start(displayName: String) {}
        func stop() {}
        func connect(to peer: Peer, isReconnect: Bool) {}
        func send(text: String, to peer: Peer) { texts.append(peer) }
        func acceptInvitation(from peer: Peer) {}
        func declineInvitation(from peer: Peer) {}
        var forgotten: [Peer] = []
        func forget(_ peer: Peer) { forgotten.append(peer) }
    }

    private final class Toasts: ToastPresenting {
        var shown: [AnyHashable] = []
        func show(id: AnyHashable, duration: TimeInterval?, content: AnyView) { shown.append(id) }
        func hide(id: AnyHashable?) {}
    }

    private let gate = Gate()
    private let nearby = Nearby()
    private let toasts = Toasts()
    private let known = InMemoryConnectionHistoryStore()
    private let defaults = UserDefaults(suiteName: "BrowserVisitorTests.\(UUID().uuidString)")!
    private let owl = BrowserVisitor(id: UUID(), emoji: "🦉", name: "Owl", browser: .init(browser: "Chrome", system: "Windows"))

    /// The app reaches nearby devices only through this wrapper.
    @Test func forgettingADevice_reachesTheServiceThatKnowsIt() {
        let fox = Peer(displayName: "🦊 Fox", deviceID: UUID(), keyFingerprint: "key")
        known.record(peer: fox)
        makeViewModel().forget(known.allRecords()[0])
        #expect(nearby.forgotten == [fox] && known.allRecords().isEmpty)
    }

    private let usage = CountingUsageGate()

    @Test func countsThePageTheVisitorsSystemAndWhatGoesToIt() {
        let viewModel = makeViewModel()
        defer { viewModel.handleBackground() }
        viewModel.browserAccess?.openSheet()
        join(owl, viewModel)
        join(owl, viewModel, returning: true)
        viewModel.sendText("hi")
        #expect(usage.events == [
            .browserPageOpened, .browserJoined(system: owl.browser.system), .sendStarted(.text, items: 1, to: .browser, from: .app),
        ])
    }

    private func makeViewModel() -> SearchViewModel {
        let viewModel = SearchViewModel(
            emoji: "🐟", name: "Fish", deviceID: UUID(),
            service: BrowserAwareNearbyService(nearby: nearby, browser: gate),
            localNetworkAccessGate: ScenarioLocalNetworkAccessGate(), networkPathMonitor: ScenarioNetworkPathMonitor(),
            connectionHistory: known, historyStore: TransferHistoryStore.preview, attachmentCache: TransferAttachmentCache(), toastCenter: toasts, haptics: ScenarioHaptics(),
            settingsDefaults: defaults, browserAccessGate: gate, usage: usage, onBack: {}
        )
        viewModel.start()
        return viewModel
    }

    private func join(_ visitor: BrowserVisitor, _ viewModel: SearchViewModel, returning: Bool = false) {
        gate.visitors.append(visitor)
        gate.events?.visitorJoined(visitor, isReturning: returning)
    }

    @Test func aVisitorIsConnectedAtOnceButNeverRemembered() {
        let viewModel = makeViewModel()
        defer { viewModel.handleBackground() }
        join(owl, viewModel)
        #expect(viewModel.connectedPeers == [owl.peer] && viewModel.isBrowserVisitor(owl.peer))
        #expect(toasts.shown.contains("visitorJoined"))
        viewModel.sendText("hi")
        #expect(gate.texts == ["hi"] && nearby.texts.isEmpty)
        #expect(known.allRecords().isEmpty && viewModel.lastRecipientName == nil)
    }

    @Test func aReturningVisitorComesBackQuietly() {
        let viewModel = makeViewModel()
        defer { viewModel.handleBackground() }
        join(owl, viewModel, returning: true)
        #expect(viewModel.connectedPeers == [owl.peer])
        #expect(!toasts.shown.contains("visitorJoined"))
    }

    @Test func aTapOpensTheSheetAndOnlyMinusRemoves() {
        let viewModel = makeViewModel()
        defer { viewModel.handleBackground() }
        join(owl, viewModel)
        viewModel.select(owl.peer)
        #expect(viewModel.browserAccess?.isSheetOpen == true && viewModel.connectedPeers == [owl.peer])
        viewModel.disconnect(from: owl.peer)
        #expect(gate.visitors.isEmpty && viewModel.discoveredPeers.isEmpty)
        #expect(!toasts.shown.contains("disconnectedPeer"))
    }

    @Test func aRenamedVisitorKeepsItsPlace() {
        let viewModel = makeViewModel()
        defer { viewModel.handleBackground() }
        join(owl, viewModel)
        viewModel.peerDiscovered(Peer(displayName: "🦊 Fox", deviceID: UUID()))
        let anna = BrowserVisitor(id: owl.id, emoji: "🦉", name: "Anna", browser: owl.browser)
        gate.visitors = [anna]
        viewModel.visitorRenamed(from: owl, to: anna)
        #expect(viewModel.discoveredPeers.map(\.displayName) == ["🦉 Anna", "🦊 Fox"])
        #expect(viewModel.connectedPeers == [anna.peer])
    }

    @Test func aDeviceWithTheSameNameGetsIt() {
        let viewModel = makeViewModel()
        defer { viewModel.handleBackground() }
        join(owl, viewModel)
        viewModel.peerDiscovered(Peer(displayName: owl.displayName, deviceID: UUID()))
        #expect(gate.yielded == [owl.displayName])
    }

    @Test func aLivePhotoIsSharedAsItsPhoto() {
        let viewModel = makeViewModel()
        defer { viewModel.handleBackground() }
        join(owl, viewModel)
        let still = URL(fileURLWithPath: "/tmp/a.heic"), video = URL(fileURLWithPath: "/tmp/a.mov")
        viewModel.sendMedia([MediaItem(fileURL: still, livePhotoVideoURL: video, fileName: "IMG_1")])
        #expect(gate.shared.first?.files == [BrowserUploadedFile(url: still, name: "IMG_1.heic")])
        #expect(gate.shared.first?.asPhotos == true)
        viewModel.sends.all.forEach { $0.cancel() }
    }

    @Test func whatVisitorsSendShowsLikeAnythingElse() async {
        let viewModel = makeViewModel()
        defer { viewModel.handleBackground() }
        join(owl, viewModel)
        viewModel.visitorSent(text: "hello", from: owl)
        #expect(viewModel.receivedMessage?.senderName == owl.displayName)
        viewModel.visitorSent([BrowserUploadedFile(url: URL(fileURLWithPath: "/tmp/none.pdf"), name: "Plan.pdf")], asPhotos: false, from: owl)
        for _ in 0..<500 where viewModel.receivedFiles == nil { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(viewModel.receivedFiles?.files.map(\.name) == ["Plan.pdf"])
    }

    @Test func startsWithTheAppOnlyWhenAskedTo() {
        let first = makeViewModel()
        #expect(gate.status == .off && !gate.staysOnUnused)
        first.browserAccess?.startsWithApp = true
        first.browserAccess?.scope = .allHistory
        first.handleBackground()
        gate.status = .off
        gate.scope = .sharedOnly
        let second = makeViewModel()
        defer { second.handleBackground() }
        #expect(gate.status != .off && gate.staysOnUnused && gate.scope == .allHistory)
    }

    @Test func theSheetTurnsSharingOnAndStopTurnsItOff() {
        let viewModel = makeViewModel()
        defer { viewModel.handleBackground() }
        viewModel.browserAccess?.openSheet()
        #expect(gate.status != .off && gate.staysOnUnused)
        viewModel.browserAccess?.closeSheet()
        #expect(gate.status != .off && !gate.staysOnUnused)
        viewModel.browserAccess?.stopSharing()
        #expect(gate.status == .off)
    }

    @Test func allHistoryDoesNotOutliveTheSharingItWasChosenFor() {
        let viewModel = makeViewModel()
        defer { viewModel.handleBackground() }
        viewModel.browserAccess?.openSheet()
        viewModel.browserAccess?.scope = .allHistory
        viewModel.browserAccess?.closeSheet()
        viewModel.browserAccess?.openSheet()
        #expect(gate.scope == .allHistory)
        viewModel.browserAccess?.stopSharing()
        viewModel.browserAccess?.openSheet()
        #expect(gate.scope == .sharedOnly)
    }

    @Test func startingWithTheAppKeepsWhatTheSheetShowedThen() {
        let first = makeViewModel()
        first.browserAccess?.openSheet()
        first.browserAccess?.scope = .allHistory
        first.browserAccess?.stopSharing()
        first.browserAccess?.openSheet()
        first.browserAccess?.startsWithApp = true
        first.handleBackground()
        gate.status = .off
        let second = makeViewModel()
        defer { second.handleBackground() }
        #expect(gate.status != .off && gate.scope == .sharedOnly)
    }
}
