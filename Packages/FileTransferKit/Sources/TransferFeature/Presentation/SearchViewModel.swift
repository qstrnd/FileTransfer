import Contacts
import CoreRating
import CoreSystemInterfaces
import CoreUI
import CoreUtilities
import Domain
import Foundation
import Observation
import OSLog
import ShareHandoff
import SwiftUI
import UIKit

private let log = Logger(subsystem: "com.qstrnd.FileTransfer", category: "Search")

@Observable
public final class SearchViewModel {
    public private(set) var emoji: String
    public private(set) var name: String

    var discoveredPeers: [Peer] = []
    /// Notifies observers after the new states are stored, unlike a plain
    /// observed property, which notifies just before. When another change is
    /// still waiting to be drawn, SwiftUI redraws inside that notification: it
    /// would read the old states and miss the new ones, leaving a connected
    /// device drawn as connecting.
    var peerStates: [Peer: PeerConnectionState] {
        get {
            _ = peerStatesRevision
            return storedPeerStates
        }
        set {
            storedPeerStates = newValue
            peerStatesRevision += 1
        }
    }
    @ObservationIgnored private var storedPeerStates: [Peer: PeerConnectionState] = [:]
    private var peerStatesRevision = 0
    /// The device asking to connect. Others wait (see `ConnectionRequestQueue`).
    var pendingInvitationFrom: Peer? = nil {
        didSet { if pendingInvitationFrom == nil, oldValue != nil { showNextRequest() } }
    }
    @ObservationIgnored private var requests = ConnectionRequestQueue()
    /// Between two prompts.
    @ObservationIgnored private var requestPause: Task<Void, Never>?
    /// Set briefly when an incoming invitation expires before the user responds.
    var expiredInvitationFrom: Peer? = nil
    /// Set when a text message arrives; cleared when the user dismisses the alert.
    var receivedMessage: TransferMessage? = nil {
        didSet { closeInHistory(oldValue?.id, unless: receivedMessage?.id) }
    }
    /// Incoming media transfers in progress, oldest first; updated as items arrive.
    var receivingMediaTransfers: [IncomingMediaTransfer] = []
    var receivingMediaTransfer: IncomingMediaTransfer? { receivingMediaTransfers.first }
    /// Set when all items of a media transfer arrive; cleared when user dismisses.
    var receivedMedia: ReceivedMediaTransfer? = nil {
        didSet {
            closeInHistory(oldValue?.id, unless: receivedMedia?.id)
            if receivedMedia == nil, oldValue != nil { showNextReceived() }
        }
    }
    /// Photos and files on their way, oldest first.
    let sends: OutgoingSends
    /// The list of sends is open. Opens by itself for one that failed.
    var showsSends = false
    /// Forwarded from SendContactUseCase — observed transitively through @Observable.
    var outgoingContactTransfer: OutgoingContactTransfer? { sendContactUseCase.outgoingTransfer }
    /// Incoming file transfers in progress, oldest first; updated as files arrive.
    var receivingFileTransfers: [IncomingFileTransfer] = []
    var receivingFileTransfer: IncomingFileTransfer? { receivingFileTransfers.first }
    /// Set when all files of a transfer arrive; cleared when user dismisses.
    var receivedFiles: ReceivedFileTransfer? = nil {
        didSet {
            closeInHistory(oldValue?.id, unless: receivedFiles?.id)
            if receivedFiles == nil, oldValue != nil { showNextReceived() }
        }
    }
    /// Transfers that arrived while the alert of another one was open.
    @ObservationIgnored private var waitingToShow: [() -> Void] = []
    /// How much of each item that is arriving is here, by transfer and item.
    private var arrivingItems: [String: [String: Double]] = [:]
    /// Set when a contact payload arrives; cleared when the user dismisses the alert.
    var receivedContact: ReceivedContactTransfer? {
        didSet { closeInHistory(oldValue?.id, unless: receivedContact?.id) }
    }
    /// Incoming batches the sender gave up on. Items of them that still
    /// arrive (an upload that finished as the cancel went out) are dropped.
    private var abandonedTransferIDs: Set<String> = []
    /// Last time anything of each incoming batch arrived, or bytes were arriving.
    private var lastReceiveActivity: [String: Date] = [:]
    /// An unfinished incoming batch with nothing arriving for this long is set
    /// aside until more arrives, or dropped when it can't go on.
    /// Longer than the sender's HTTP retries (about 100 s at worst).
    nonisolated static let receiveStallTimeout: TimeInterval = 120
    /// The same once the connection to the sender is gone too: until then it's
    /// shown as connected, and it most likely isn't there anymore.
    nonisolated static let receiveStallTimeoutWithoutConnection: TimeInterval = 10
    /// How long a device Bonjour lost gets to answer over its connection.
    nonisolated static let lostPeerGrace: Duration = .seconds(3)
    /// Wait before connecting again after a connection broke. A device that's
    /// gone is lost by Bonjour within that time.
    nonisolated static let reconnectDelay: Duration = .seconds(4)
    /// Live transfer history — reads directly from the @Observable store.
    var transferHistory: [TransferRecord] { historyStore.records }

    /// The ⋯ menu's settings (history retention), extracted into its own
    /// component view model. Owns persistence and history auto-cleaning.
    public let settings: SettingsMenuViewModel
    /// Whether what was just received stays in the history.
    let receivedHistory: ReceivedHistoryViewModel

    /// The web page for devices without the app. Nil hides its button.
    public let browserAccess: BrowserAccessViewModel?

    /// Whether new transfers are being recorded to history.
    var isHistoryEnabled: Bool { settings.isHistoryEnabled }

    // MARK: - Pasteboard sharing

    /// Set when the user taps Pasteboard; drives the confirmation preview alert.
    /// Cleared on cancel or after the share is confirmed. (Whether the button is
    /// enabled — i.e. the pasteboard has content — is detected by the curtain
    /// itself, see `TransferCurtainViewController.refreshPasteboardAvailability`.)
    var pendingPasteboardShare: PasteboardShareContent?
    /// Closes the UIKit screens that would hide what was just shared.
    private let closeScreens: () -> Void
    /// Whether the Search screen is in front, with nothing presented over it.
    private let isScreenClear: () -> Bool
    /// Nil never asks for a rating (scenarios, tests).
    private let rating: AskForRatingUseCase?
    private let usage: (any UsageGate)?
    /// Items shared in from another app's share sheet, waiting for devices.
    public var pendingSharedItems: ShareSendPlan? { shareHandoffUseCase.pending }

    /// The only device the pending pasteboard share goes to, when it was
    /// started from "Send to <last device>"; nil sends to every connected one.
    private var pendingPasteboardTarget: Peer?
    /// Who left the shared items.
    @ObservationIgnored private var sharedItemsOrigin = SendOrigin.shareSheet

    // MARK: - Quick resend

    /// Name of the device something was last sent to, for the ⋯ menu's
    /// "Send to <device>". Its current name when it's nearby. Nil until
    /// something has been sent.
    var lastRecipientName: String? {
        guard let record = quickResendUseCase.lastRecipient else { return nil }
        return QuickResendPolicy.nearbyPeer(for: record, among: discoveredPeers)?.displayName
            ?? record.displayName
    }
    /// Set when "Send to <last device>" is connected and ready: the screen
    /// asks what to send to it. Cleared by the screen.
    public var quickSendPeer: Peer?

    /// Sorted by name: `peerStates` is a dictionary, whose order changes from
    /// launch to launch, and this order shows in history (a group send's avatars).
    public var connectedPeers: [Peer] {
        peerStates.filter { $0.value == .connected }.map(\.key).sorted { $0.displayName < $1.displayName }
    }

    /// Every device in the order it was found, those connected ahead of the rest.
    var peersConnectedFirst: [Peer] {
        PeerPresence.connectedFirst(discoveredPeers) { peerStates[$0] == .connected }
    }

    /// nil while the self-discovery probe is checking, true once it confirms
    /// local network access, false if it couldn't within the timeout (Local
    /// Network permission off, or no Wi-Fi — the probe can't tell which).
    var localNetworkAccessConfirmed: Bool?
    var isLocalNetworkUnconfirmed: Bool { localNetworkAccessConfirmed == false }
    /// Guards `checkLocalNetworkAccess` against re-entry while a probe is in flight.
    private var isCheckingLocalNetworkAccess = false

    /// Read when it's needed: the key it comes from can be locked at launch.
    private let ownID: () -> UUID
    private var deviceID: UUID { ownID() }
    private let service: any NearbySessionService
    private let localNetworkAccessGate: any LocalNetworkAccessGate
    private let networkPathMonitor: any NetworkPathMonitoring
    private let connectionHistory: any ConnectionHistoryStore
    /// The devices connected before, and which are trusted.
    public let devices: KnownDevicesViewModel
    private let historyStore: any TransferHistoryStoring
    private let attachmentCache: any AttachmentCacheGate
    private let onBack: () -> Void
    private var isStarted = false
    public let mediaSavingGate: any MediaSavingGate
    #if DEBUG
    /// The `viewer` scenario opens the newest transfer's photos and documents.
    public var opensLatestTransfer = false
    #endif
    public let historyThumbnailGate: any HistoryThumbnailGate
    private let contactShareService = ContactShareService()
    private let sessionAdapter = PeerSessionAdapter()
    private let sendMediaUseCase: SendMediaUseCase
    private let sendContactUseCase: SendContactUseCase
    private let sendFileUseCase: SendFileUseCase
    private let shareHandoffUseCase: ShareHandoffUseCase
    private let quickResendUseCase: QuickResendUseCase
    private let linkHandler: (any LinkHandlingGate)?
    let fileSaveService = FileSaveService()
    private let toastCenter: any ToastPresenting
    public let haptics: any HapticsGate

    /// Tracks peers we invited with isReconnect=true so peerConnected can show the toast.
    private var reconnectingPeers: Set<Peer.ID> = []
    /// The current connection attempt per peer, so an older one's timer is ignored.
    private var connectAttempts: [Peer.ID: UUID] = [:]
    /// The latest request of each device, so an older one's timer is ignored.
    private var requestIDs: [Peer.ID: UUID] = [:]
    /// Subset of reconnectingPeers: those initiated within 10 s of launch or foreground-return.
    /// Used to show "Connections are restored" on the relaunched side instead of "NAME is connected".
    private var recentlyLaunchedPeers: Set<Peer.ID> = []
    /// Tracks the last received pong timestamp per peer for keepalive detection.
    private var lastPongReceived: [Peer.ID: Date] = [:]
    private var keepaliveTask: Task<Void, Never>?
    /// When each discovered peer was last reported; drives `sweepAbsentPeers`.
    private var presence = PeerPresence()
    private var presenceSweepTask: Task<Void, Never>?
    /// True during the brief window after returning from background, so maybeAutoReconnect
    /// always initiates — ensuring the returning device sees "Connections are restored".
    private var isReturningFromBackground = false
    /// True for 10 s after any launch (cold or foreground-return). Auto-reconnects during
    /// this window show "Connections are restored" on this device, not "NAME is connected".
    private var isRecentlyLaunched = false
    /// Peers for which peerLost fired while they were connecting/connected.
    /// Eviction from discoveredPeers is deferred until peerDisconnected fires.
    private var pendingLostPeers: Set<Peer.ID> = []
    /// Peers the user explicitly disconnected from this session.
    /// Auto-reconnect is suppressed for these peers until handleForeground resets the session.
    private var manuallyDisconnectedPeers: Set<Peer.ID> = []
    /// Peers that disconnected on purpose, or whose version doesn't fit. This
    /// device doesn't connect to them by itself until they went away and came
    /// back.
    private var goodbyes: Set<Peer.ID> = []
    /// The ID a device was first shown under. Its place on screen goes by it,
    /// so it doesn't blink when it turns out who it is.
    @ObservationIgnored private var placeIDs: [Peer.ID: Peer.ID] = [:]
    /// Asked whether to disconnect, since a transfer with them is running.
    private(set) var disconnectQuestion: [Peer]?
    /// Peers whose session dropped mid-transfer (e.g. the sender backgrounded
    /// and later suspended while its upload keeps running in nsurlsessiond).
    /// They stay visibly connected until the transfer finishes, then the
    /// deferred disconnect is applied by `flushPendingDisconnects`.
    private var pendingDisconnects: [Peer.ID: Peer] = [:]
    /// Background-grace timer: when background transfer is off and a send is in
    /// flight, backgrounding holds the connection for 5s (see `handleBackground`)
    /// instead of tearing it down, so a quick return keeps the transfer alive.
    private var backgroundGraceTimer: Task<Void, Never>?
    private var backgroundGraceTaskID: UIBackgroundTaskIdentifier = .invalid

    /// A request nobody answered is over after this.
    private let requestTimeout: Duration

    public init(
        emoji: String,
        name: String,
        deviceID: @autoclosure @escaping () -> UUID,
        service: any NearbySessionService,
        localNetworkAccessGate: any LocalNetworkAccessGate,
        networkPathMonitor: any NetworkPathMonitoring,
        connectionHistory: any ConnectionHistoryStore,
        historyStore: any TransferHistoryStoring,
        attachmentCache: any AttachmentCacheGate,
        mediaSavingGate: any MediaSavingGate = MediaSaveService(),
        historyThumbnailGate: any HistoryThumbnailGate = HistoryThumbnailService(),
        toastCenter: any ToastPresenting = ToastCenter.shared,
        haptics: any HapticsGate,
        settingsDefaults: UserDefaults = .standard,
        shareInbox: (any ShareHandoffInboxGate)? = nil,
        browserAccessGate: (any BrowserAccessGate)? = nil,
        linkHandler: (any LinkHandlingGate)? = nil,
        closeScreens: @escaping () -> Void = { OpenScreens.closeForSharedItems() },
        isScreenClear: @escaping () -> Bool = { OpenScreens.areNone },
        rating: AskForRatingUseCase? = nil,
        usage: (any UsageGate)? = nil,
        requestTimeout: Duration = .seconds(ConnectionPolicy.requestTimeout),
        onBack: @escaping () -> Void
    ) {
        self.requestTimeout = requestTimeout
        self.linkHandler = linkHandler
        self.closeScreens = closeScreens
        self.isScreenClear = isScreenClear
        self.rating = rating
        self.usage = usage
        self.quickResendUseCase = QuickResendUseCase(history: connectionHistory)
        self.emoji = emoji
        self.name = name
        ownID = deviceID
        self.service = service
        self.localNetworkAccessGate = localNetworkAccessGate
        self.networkPathMonitor = networkPathMonitor
        self.connectionHistory = connectionHistory
        self.devices = KnownDevicesViewModel(service: service, history: connectionHistory, haptics: haptics)
        self.historyStore = historyStore
        self.attachmentCache = attachmentCache
        self.mediaSavingGate = mediaSavingGate
        self.historyThumbnailGate = historyThumbnailGate
        self.toastCenter = toastCenter
        self.haptics = haptics
        self.onBack = onBack
        self.sends = OutgoingSends(history: historyStore, attachmentCache: attachmentCache, haptics: haptics)
        self.sendMediaUseCase = SendMediaUseCase(session: service, sends: sends, attachmentCache: attachmentCache)
        self.sendContactUseCase = SendContactUseCase(session: service, history: historyStore)
        self.sendFileUseCase = SendFileUseCase(session: service, sends: sends, attachmentCache: attachmentCache)
        self.shareHandoffUseCase = ShareHandoffUseCase(inbox: shareInbox)
        // Owns the retention setting and the launch-time / on-change history clean.
        self.settings = SettingsMenuViewModel(
            historyStore: historyStore, attachmentCache: attachmentCache, defaults: settingsDefaults, usage: usage,
            applyEncryption: { service.setEncryptsFiles($0) }
        )
        self.receivedHistory = ReceivedHistoryViewModel(
            settings: settings, historyStore: historyStore, attachmentCache: attachmentCache
        )
        self.browserAccess = browserAccessGate.map {
            BrowserAccessViewModel(gate: $0, hostName: "\(emoji) \(name)", haptics: haptics, defaults: settingsDefaults, usage: usage)
        }
        sessionAdapter.events = self
        devices.trust.onEnd = { [weak self] in self?.trustEnded(with: $0, $1) }
        sends.onEnd = { [weak self] in self?.sendEnded($0, bytes: $1) }
        // A path change (e.g. Airplane Mode toggled from Control Center, which
        // never backgrounds the app) is a hint to recheck — not a verdict by
        // itself, so this just re-runs the same probe `checkLocalNetworkAccess` does.
        self.networkPathMonitor.onChange = { [weak self] in
            self?.checkLocalNetworkAccess()
            self?.browserAccess?.networkChanged()
        }
    }

    // MARK: - Lifecycle

    /// The screen appears again whenever something that covered it goes away
    /// (a picker, the viewer, the profile screen); only the first time counts.
    public func start() {
        guard !isStarted else { return }
        isStarted = true
        log.info("start — emoji=\(self.emoji, privacy: .private(mask: .hash))")
        isRecentlyLaunched = true
        Task {
            try? await Task.sleep(for: .seconds(10))
            isRecentlyLaunched = false
        }
        service.delegate = sessionAdapter
        browserAccess?.start(events: self)
        service.start(displayName: "\(emoji) \(name)")
        startKeepalive()
        startPresenceSweep()
        checkLocalNetworkAccess()
        networkPathMonitor.start()
        refreshSharedItems()
    }

    /// The user edited their profile. Connections stay, and the other devices
    /// hear the new name.
    public func changeProfile(emoji: String, name: String) {
        guard emoji != self.emoji || name != self.name else { return }
        log.info("changeProfile")
        self.emoji = emoji
        self.name = name
        browserAccess?.hostName = "\(emoji) \(name)"
        service.start(displayName: "\(emoji) \(name)")
    }

    /// Probes local network access via self-discovery (see `LocalNetworkAccessGate`).
    /// Triggered on launch, on returning to the foreground, and by
    /// `networkPathMonitor` whenever the OS reports a real path change —
    /// deliberately never on a fixed timer, since rechecking on a schedule
    /// made the empty state flicker between "Searching..." and the notice
    /// even when nothing had actually changed.
    ///
    /// Guarded against re-entry: `LocalNetworkAccessGate.check` restarts its
    /// probe (and its own timeout) on every call, so if `networkPathMonitor`
    /// fires again while a probe is still running — e.g. its initial delivery
    /// racing the explicit call from `start()` — a naive recheck would keep
    /// cancelling the timeout before it ever elapses, leaving
    /// `localNetworkAccessConfirmed` stuck at nil (which reads as "still
    /// searching", not "confirmed unreachable") forever. Letting the current
    /// probe finish first guarantees it always gets its full window.
    private func checkLocalNetworkAccess() {
        guard !isCheckingLocalNetworkAccess else { return }
        isCheckingLocalNetworkAccess = true
        localNetworkAccessConfirmed = nil
        localNetworkAccessGate.check(timeout: 4) { [weak self] confirmed in
            self?.isCheckingLocalNetworkAccess = false
            self?.localNetworkAccessConfirmed = confirmed
        }
    }

    /// Called the moment the app enters the background.
    /// Normally stops the service so peers hear about it
    /// immediately rather than waiting for the session to time out.
    ///
    /// Exception — when background transfer is off and a send is in flight:
    /// the transfer only runs while the app is foreground, so instead of
    /// killing it the instant the user leaves, the connection is held for a
    /// 5-second grace under a background task. Returning within 5s resumes it
    /// (see `handleForeground`); otherwise the grace expires and the
    /// connection breaks like a normal background stop.
    public func handleBackground() {
        service.setInBackground(true)
        stopKeepalive()
        stopPresenceSweep()
        // Auto-clean expired history whenever the app leaves the foreground.
        settings.cleanHistory()
        if !TransferFeatureFlags.backgroundTransferAndLiveActivity, hasActiveOutgoingTransfer {
            beginBackgroundGrace()
            return
        }
        log.info("handleBackground — stopping service")
        performBackgroundStop()
    }

    /// True while an outgoing media/file send is still in progress.
    private var hasActiveOutgoingTransfer: Bool { sends.isAnyUnfinished }

    private func performBackgroundStop() {
        // Clear state first so the .notConnected callbacks that service.stop()
        // triggers find an already-clean peerStates and don't show spurious toasts.
        requests.removeAll()
        withAnimation {
            peerStates = [:]
            discoveredPeers = []
            pendingInvitationFrom = nil
            expiredInvitationFrom = nil
        }
        pendingDisconnects = [:]
        service.stop()
    }

    // MARK: - Background grace

    private func beginBackgroundGrace() {
        log.info("handleBackground — holding connection 5s (background sending off, send in flight)")
        endBackgroundGraceTask()
        backgroundGraceTaskID = UIApplication.shared.beginBackgroundTask(withName: "ft.sendGrace") { [weak self] in
            self?.expireBackgroundGrace()
        }
        backgroundGraceTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            self?.expireBackgroundGrace()
        }
    }

    /// Grace ran out (still backgrounded after 5s, or iOS reclaimed the task):
    /// break the connection like a normal background stop.
    private func expireBackgroundGrace() {
        guard backgroundGraceTimer != nil else { return }
        log.info("background grace expired — breaking connection")
        backgroundGraceTimer?.cancel()
        backgroundGraceTimer = nil
        performBackgroundStop()
        endBackgroundGraceTask()
    }

    /// Cancels a pending grace without breaking the connection (used on resume).
    private func cancelBackgroundGrace() {
        backgroundGraceTimer?.cancel()
        backgroundGraceTimer = nil
        endBackgroundGraceTask()
    }

    private func endBackgroundGraceTask() {
        guard backgroundGraceTaskID != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundGraceTaskID)
        backgroundGraceTaskID = .invalid
    }

    /// Called when the app returns to the foreground. Tears down the current
    /// connections (disconnecting all peers) and restarts advertising/browsing
    /// so discovery begins fresh without stale peer state.
    public func handleForeground() {
        service.setInBackground(false)
        refreshSharedItems()
        // Returned within the background grace: the connection was never torn
        // down, so resume the in-flight transfer instead of resetting.
        if backgroundGraceTimer != nil {
            log.info("handleForeground — within grace; resuming preserved connection")
            cancelBackgroundGrace()
            startKeepalive()
            startPresenceSweep()
            checkLocalNetworkAccess()
            return
        }
        log.info("handleForeground — resetting session")
        isReturningFromBackground = true
        isRecentlyLaunched = true
        Task {
            try? await Task.sleep(for: .seconds(10))
            isReturningFromBackground = false
            isRecentlyLaunched = false
        }
        reconnectingPeers = []
        recentlyLaunchedPeers = []
        lastPongReceived = [:]
        pendingLostPeers = []
        manuallyDisconnectedPeers = []
        goodbyes = []
        disconnectQuestion = nil
        pendingDisconnects = [:]
        // Clear state BEFORE stopping so that any async delegate callbacks
        // triggered by session.disconnect() land on an already-clean map
        // and cannot re-set peers to .connected.
        requests.removeAll()
        withAnimation {
            peerStates = [:]
            discoveredPeers = []
            pendingInvitationFrom = nil
            expiredInvitationFrom = nil
        }
        presence.reset()
        service.stop()
        service.start(displayName: "\(emoji) \(name)")
        // handleBackground stopped it; without this, connected devices were
        // never pinged again after the first trip to the background.
        startKeepalive()
        startPresenceSweep()
        checkLocalNetworkAccess()
    }

    public func goBack() {
        log.info("goBack")
        haptics.light()
        onBack()
    }

    // MARK: - Actions

    public func connect(to peer: Peer) {
        haptics.light()
        // The user asked for this device by name: lift a manual disconnect.
        manuallyDisconnectedPeers.remove(peer.id)
        // A device we've connected to before lets us in without a prompt.
        initiateConnect(to: peer, isReconnect: ConnectionPolicy.canReconnect(to: peer, history: connectionHistory))
        // The "is connected" toast is for connections nobody tapped for.
        reconnectingPeers.remove(peer.id)
        recentlyLaunchedPeers.remove(peer.id)
    }

    /// Stops waiting for `peer` to answer, and tells it the request is off.
    func cancelConnect(to peer: Peer) {
        guard let next = (peerStates[peer] ?? .idle).applying(.cancelRequest) else { return }
        log.info("cancelConnect — peer=\(peer.displayName, privacy: .private(mask: .hash))")
        haptics.light()
        connectAttempts.removeValue(forKey: peer.id)
        reconnectingPeers.remove(peer.id)
        recentlyLaunchedPeers.remove(peer.id)
        // Auto-connect must not start over what the user just stopped.
        manuallyDisconnectedPeers.insert(peer.id)
        connectionFailed(peer)
        withAnimation(.spring(duration: 0.4)) { peerStates[peer] = next }
        service.cancelConnection(to: peer)
        // It left while we were waiting (see peerLost).
        if pendingLostPeers.remove(peer.id) != nil {
            withAnimation(.spring(duration: 0.35)) { evictPeer(peer) }
        }
    }

    private func initiateConnect(to peer: Peer, isReconnect: Bool) {
        let current = peerStates[peer] ?? .idle
        log.info("connect — peer=\(peer.displayName, privacy: .private(mask: .hash)) isReconnect=\(isReconnect) currentState=\(String(describing: current), privacy: .public)")
        goodbyes.remove(peer.id)
        guard ConnectionPolicy.canInitiate(from: current),
              let next = current.applying(.initiateConnection) else {
            log.warning("connect — blocked by policy from state \(String(describing: current), privacy: .public)")
            return
        }
        peerStates[peer] = next
        if isReconnect {
            reconnectingPeers.insert(peer.id)
            if isRecentlyLaunched { recentlyLaunchedPeers.insert(peer.id) }
        }
        service.connect(to: peer, isReconnect: isReconnect)

        let attempt = UUID()
        connectAttempts[peer.id] = attempt
        // Failsafe: fires 3 s after the request times out, so the service's own
        // didDisconnect has a chance to set the proper .rejected state first.
        Task {
            try? await Task.sleep(for: requestTimeout + .seconds(3))
            // A cancelled attempt's timer must not end the one after it.
            if peerStates[peer] == .connecting, connectAttempts[peer.id] == attempt {
                log.warning("connect — failsafe fired for \(peer.displayName, privacy: .private(mask: .hash)); resetting to idle")
                connectionFailed(peer)
                haptics.heavy()
                withAnimation(.spring(duration: 0.4)) { peerStates[peer] = .idle }
                reconnectingPeers.remove(peer.id)
            }
        }
    }

    func disconnectAll() { askToDisconnect(from: connectedPeers) }

    /// Disconnects, but asks first while a transfer with any of them is running.
    public func askToDisconnect(from peers: [Peer]) {
        guard peers.contains(where: hasActiveTransfer) else { return peers.forEach(disconnect) }
        haptics.warning()
        disconnectQuestion = peers
    }

    func answerDisconnectQuestion(_ disconnects: Bool) {
        let peers = disconnectQuestion ?? []
        disconnectQuestion = nil
        if disconnects { peers.filter(connectedPeers.contains).forEach(disconnect) }
    }

    /// Sends text to every connected device, or only to `target` (a quick
    /// resend). A message that is a single web URL arrives as a link; it
    /// still travels as text, so older app versions show it as text.
    func sendText(_ text: String, to target: Peer? = nil, from origin: SendOrigin = .app) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard let peers = recipients(for: target), !peers.isEmpty else { return }
        for peer in peers {
            service.send(text: trimmed, to: peer)
        }
        rememberRecipients(peers)
        countSend(SharedLink.url(in: trimmed) == nil ? .text : .link, items: 1, to: peers, from: origin)
        addRecord(TransferRecord(
            peers: peers,
            direction: .sent,
            type: .text,
            detail: trimmed
        ))
    }

    public func sendMedia(_ items: [MediaItem], to target: Peer? = nil, from origin: SendOrigin = .app) {
        guard let peers = recipients(for: target), !peers.isEmpty else { return }
        rememberRecipients(peers)
        countSend(.media, items: items.count, to: peers, from: origin)
        sendMediaUseCase.send(items, to: peers)
    }

    // MARK: - Sends under way

    var sendStatuses: [SendingTransferStatus] {
        sends.all.compactMap { $0.status(connected: connectedPeers) } + [outgoingContactTransfer?.sendingStatus].compactMap(\.self)
    }

    /// Stops a send in flight. Connections, and other sends, stay up.
    func cancelSend(_ id: UUID) {
        if id == outgoingContactTransfer?.id { return abortContactTransfer() }
        sends[id]?.cancel()
        closeSendsWhenEmpty()
    }

    func retrySend(_ id: UUID) { sends[id]?.retry(connected: connectedPeers) }

    func closeSend(_ id: UUID) {
        sends[id]?.dismiss()
        closeSendsWhenEmpty()
    }

    /// So the next send starts with a closed list again.
    func closeSendsWhenEmpty() {
        if sends.all.isEmpty { showsSends = false }
    }

    private func sendEnded(_ outcome: SendOutcome, bytes: Double) {
        usage?.count(.sendEnded(outcome, bytes: bytes))
        transferEnded(successfully: outcome == .sent)
        // Not for one the user cancelled.
        if sends.all.contains(where: { $0.transfer?.isComplete == true && $0.transfer?.hasFailed == true }) { showsSends = true }
    }

    func sendContacts(_ contacts: [CNContact]) {
        sendContactUseCase.send(contacts, to: connectedPeers)
    }

    func abortContactTransfer() {
        sendContactUseCase.abort()
    }

    public func sendFiles(_ urls: [URL], to target: Peer? = nil, from origin: SendOrigin = .app) {
        guard let peers = recipients(for: target), !peers.isEmpty else { return }
        rememberRecipients(peers)
        countSend(urls.contains(where: \.hasDirectoryPath) ? .folder : .files, items: urls.count, to: peers, from: origin)
        sendFileUseCase.send(urls, to: peers)
    }

    private func countSend(_ kind: UsageEvent.SendKind, items: Int, to peers: [Peer], from origin: SendOrigin) {
        guard items > 0 else { return }
        let visitors = peers.count(where: isBrowserVisitor)
        let destination: UsageEvent.SendDestination = visitors == 0 ? .app : visitors == peers.count ? .browser : .both
        usage?.count(.sendStarted(kind, items: items, to: destination, from: origin))
    }

    /// Who a send goes to: every connected device, or just `target` when it
    /// is still connected. Nil (after a warning) when `target` isn't.
    private func recipients(for target: Peer?) -> [Peer]? {
        guard let target else { return connectedPeers }
        guard connectedPeers.contains(target) else {
            haptics.warning()
            toastCenter.show(id: "quickSendNotConnected", duration: 3) {
                PeerToastCapsule(peer: target, message: String(localized: "isn’t connected", comment: "Follows a device name in a toast"))
            }
            return nil
        }
        return [target]
    }

    /// Remembers the devices a send went to, for "Send to <last device>".
    /// Uses the discovered entry of each, which carries its device ID.
    private func rememberRecipients(_ peers: [Peer]) {
        // A browser visitor is a new one each time, so it can't be sent to later.
        let known = peers.filter { !isBrowserVisitor($0) }.map { peer in discoveredPeers.first { $0 == peer } ?? peer }
        quickResendUseCase.recordSend(to: known)
    }

    // MARK: - Quick resend

    /// "Send to <last device>": connects to the device something was last
    /// sent to when needed, then asks what to send (see `quickSendPeer`).
    public func quickResend() {
        haptics.light()
        switch quickResendUseCase.begin(discovered: discoveredPeers, states: peerStates) {
        case .noRecipient:
            break
        case .notNearby(let displayName):
            haptics.warning()
            toastCenter.show(id: "quickSendNotNearby", duration: 3) {
                PeerToastCapsule(peer: Peer(displayName: displayName), message: String(localized: "isn’t nearby", comment: "Follows a device name in a toast"))
            }
        case .ready(let peer):
            quickSendPeer = peer
        case .connect(let peer):
            // The user asked for this device by name: lift a manual disconnect,
            // and use the reconnect invitation, which a device that knows us
            // accepts on its own when its auto-connect is on.
            manuallyDisconnectedPeers.remove(peer.id)
            initiateConnect(to: peer, isReconnect: true)
            // No "is connected" / "Connections are restored" toast: the
            // what-to-send dialog that follows is the confirmation.
            reconnectingPeers.remove(peer.id)
            recentlyLaunchedPeers.remove(peer.id)
        case .waitForConnection:
            break
        }
    }

    // MARK: - Received links

    /// Opens a received link in the browser, on the user's tap only. Anything
    /// but an http(s) link is refused.
    func openLink(_ url: URL) {
        guard SharedLink.isOpenable(url) else { return }
        haptics.light()
        linkHandler?.open(url)
    }

    func shareLink(_ url: URL) {
        guard SharedLink.isOpenable(url) else { return }
        linkHandler?.share(url)
    }

    /// Stops the file send in flight. Connections stay up.

    /// Sends a history record again, to the currently connected devices (the ⋯
    /// menu's "Send to 2 devices"): a message as text, photos through the media
    /// path, everything else through the file path.
    func resendFromHistory(_ record: TransferRecord) {
        guard !connectedPeers.isEmpty else {
            haptics.warning()
            toastCenter.show(
                id: "resendNoPeers", duration: 3,
                content: AnyView(WarningToastCapsule(text: String(localized: "Select a device to share with first")))
            )
            return
        }
        if record.type == .text {
            sendText(record.detail ?? "", from: .history)
            return
        }
        let urls = record.attachmentURLs
        guard !urls.isEmpty else { return }
        if record.type == .photo {
            sendMedia(urls.map {
                MediaItem(fileURL: $0, livePhotoVideoURL: nil,
                          fileName: $0.deletingPathExtension().lastPathComponent)
            }, from: .history)
        } else {
            sendFiles(urls, from: .history)
        }
    }

    // MARK: - Pasteboard sharing

    /// Reads and classifies the pasteboard, then asks for confirmation. Reading
    /// here is what surfaces the system paste banner — done only on explicit tap.
    func beginPasteboardShare(to target: Peer? = nil) {
        guard let content = PasteboardShareImporter.read() else {
            haptics.warning()
            toastCenter.show(
                id: "pasteboardEmpty", duration: 3,
                content: AnyView(WarningToastCapsule(text: String(localized: "Nothing on the pasteboard to share")))
            )
            return
        }
        pendingPasteboardTarget = target
        pendingPasteboardShare = content
    }

    /// Confirmed by the user: routes the content to the matching send path.
    func confirmPasteboardShare() {
        guard let content = pendingPasteboardShare else { return }
        let target = pendingPasteboardTarget
        pendingPasteboardShare = nil
        pendingPasteboardTarget = nil
        haptics.light()
        switch content {
        case .text(let text):
            sendText(text, to: target, from: .clipboard)
        case .link(let url):
            sendText(url.absoluteString, to: target, from: .clipboard)
        case .images(let urls):
            let items = urls.map { MediaItem(fileURL: $0, livePhotoVideoURL: nil, fileName: nil) }
            sendMedia(items, to: target, from: .clipboard)
        case .files(let files):
            sendFiles(files.map(\.url), to: target, from: .clipboard)
        }
    }

    /// Dismissed without sharing: drop the content and clean up its temp files.
    func cancelPasteboardShare() {
        if let content = pendingPasteboardShare {
            PasteboardShareImporter.cleanUp(content)
        }
        pendingPasteboardShare = nil
        pendingPasteboardTarget = nil
    }

    // MARK: - Items shared from other apps

    /// Picks up a share left by the share extension. Runs on start, on
    /// returning to the foreground, and when the extension opens the app.
    public func refreshSharedItems(from origin: SendOrigin = .shareSheet) {
        let previous = pendingSharedItems?.id
        shareHandoffUseCase.refresh(
            sendOnScreen: !sends.all.isEmpty
        )
        if let id = pendingSharedItems?.id, id != previous {
            sharedItemsOrigin = origin
            closeScreens()
        }
        sendToChosenDevice()
    }

    /// The device a shortcut sends the shared items to, while they wait for it.
    var sharedItemsRecipient: ShareRecipient? { shareHandoffUseCase.recipient }

    /// Takes the next step towards the device a shortcut named: nothing while
    /// it isn't nearby, then connecting, then sending.
    private func sendToChosenDevice() {
        guard let recipient = shareHandoffUseCase.recipient,
              let peer = discoveredPeers.first(where: { $0.deviceID == recipient.deviceID }) else { return }
        switch peerStates[peer] ?? .idle {
        case .connected: sendSharedItems(to: peer)
        case .idle: connect(to: peer)
        case .connecting, .rejected: break
        }
    }

    private func connectionFailed(_ peer: Peer) {
        quickResendUseCase.connectionFailed(peer)
        if shareHandoffUseCase.recipient?.deviceID == peer.deviceID { shareHandoffUseCase.stopWaiting() }
    }

    /// Sends the shared items to the connected devices. Needs at least one,
    /// like every other send; the items stay on offer until then.
    func sendSharedItems(to target: Peer? = nil) {
        guard target != nil || !connectedPeers.isEmpty else {
            haptics.warning()
            toastCenter.show(
                id: "sharedItemsNoPeers", duration: 3,
                content: AnyView(WarningToastCapsule(text: String(localized: "Select a device to share with first")))
            )
            return
        }
        guard let plan = shareHandoffUseCase.claim() else {
            haptics.warning()
            toastCenter.show(
                id: "sharedItemsGone", duration: 3,
                content: AnyView(WarningToastCapsule(text: String(localized: "The shared items are no longer available")))
            )
            return
        }
        haptics.light()
        if let text = plan.text { sendText(text, to: target, from: sharedItemsOrigin) }
        switch plan.attachments {
        case .none:
            break
        case .media(let files):
            sendMedia(files.map { MediaItem(fileURL: $0.url, livePhotoVideoURL: nil, fileName: $0.baseName) }, to: target, from: sharedItemsOrigin)
        case .files(let files):
            sendFiles(files.map(\.url), to: target, from: sharedItemsOrigin)
        }
    }

    /// A widget or control found nothing it could offer to send.
    public func showNothingToSend(_ reason: String) {
        haptics.warning()
        toastCenter.show(id: "nothingToSend", duration: 4, content: AnyView(WarningToastCapsule(text: reason)))
    }

    /// Makes way for items shared from another app. What needs an answer stays
    /// (a connection request, a send in progress), and so does something
    /// received that isn't in the history: closing it would lose it.
    func closeWindowsForSharedItems() {
        browserAccess?.closeSheet()
        quickSendPeer = nil
        if pendingPasteboardShare != nil { cancelPasteboardShare() }
        if let id = receivedMessage?.id, receivedHistory.keeps(id) { receivedMessage = nil }
        if let id = receivedMedia?.id, receivedHistory.keeps(id) { receivedMedia = nil }
        if let id = receivedFiles?.id, receivedHistory.keeps(id) { receivedFiles = nil }
    }

    /// Dropped without sending: deletes the copies.
    func discardSharedItems() {
        shareHandoffUseCase.discard()
    }

    func shareReceivedContact(vCardData: Data) {
        let name = receivedContact.map { Peer.parseDisplayName($0.senderName).name } ?? ""
        contactShareService.share(vCardData: vCardData, senderName: name)
    }

    private func closeInHistory(_ old: UUID?, unless current: UUID?) {
        if let old, old != current { receivedHistory.closed(old) }
    }

    private func addRecord(_ record: TransferRecord) {
        historyStore.add(record)
    }

    func deleteHistoryRecord(_ id: UUID) {
        historyStore.delete(id)
        attachmentCache.delete(recordID: id)
    }

    // MARK: - Presence sweep

    /// How often the peer list is checked against a fresh scan.
    static let presenceSweepInterval: Duration = .seconds(20)
    /// How long a fresh scan gets to report the peers still nearby.
    static let presenceRescanGrace: Duration = .seconds(5)

    private func startPresenceSweep() {
        presenceSweepTask?.cancel()
        presenceSweepTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.presenceSweepInterval)
                guard !Task.isCancelled else { return }
                await self?.sweepAbsentPeers()
            }
        }
    }

    private func stopPresenceSweep() {
        presenceSweepTask?.cancel()
        presenceSweepTask = nil
    }

    /// Scans again and drops the idle peers the scan doesn't find, so the list
    /// shows only peers that are online even when discovery never reported
    /// them leaving. Connected peers are left to the keepalive.
    // Internal so tests can run one sweep without waiting for the interval.
    func sweepAbsentPeers(grace: Duration = presenceRescanGrace) async {
        // Restarting the scan could interrupt an invitation that is in flight.
        guard !peerStates.values.contains(.connecting) else { return }
        let scanStart = Date.now
        service.refreshDiscovery()
        try? await Task.sleep(for: grace)
        guard !Task.isCancelled else { return }
        let absent = presence.peersNotSeen(since: scanStart, among: discoveredPeers)
            .filter { [.idle, .rejected].contains(peerStates[$0] ?? .idle) }
        guard !absent.isEmpty else { return }
        log.info("sweepAbsentPeers — dropping \(absent.map(\.displayName), privacy: .private(mask: .hash))")
        withAnimation(.spring(duration: 0.35)) {
            for peer in absent { evictPeer(peer) }
        }
    }

    // MARK: - Keepalive

    private func startKeepalive() {
        keepaliveTask?.cancel()
        keepaliveTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled else { return }
                checkKeepalive()
            }
        }
    }

    private func stopKeepalive() {
        keepaliveTask?.cancel()
        keepaliveTask = nil
        lastPongReceived = [:]
    }

    private func checkKeepalive() { checkKeepalive(now: .now) }

    // Internal so tests can inject a specific timestamp without waiting real time.
    func checkKeepalive(now: Date) {
        dropStalledReception(now: now)
        flushPendingDisconnects()
        for peer in connectedPeers {
            // Session already dropped, disconnect deferred until the transfer
            // finishes — nothing to ping or police.
            guard pendingDisconnects[peer.id] == nil else { continue }
            if let last = lastPongReceived[peer.id], now.timeIntervalSince(last) > 15,
               !hasActiveTransfer(with: peer) {
                // Stale pongs during an active transfer are expected (the peer
                // may be backgrounded/suspended while its upload continues) —
                // policing resumes once the transfer is done.
                log.warning("keepalive — no pong from \(peer.displayName, privacy: .private(mask: .hash)), disconnecting")
                haptics.heavy()
                service.disconnect(from: peer)
            } else {
                service.sendPing(to: peer)
            }
        }
    }

    // MARK: - Transfer-aware disconnect deferral

    /// True while any transfer involving `peer` is running: an incoming
    /// media/file transfer from them, or a send they are among the devices of.
    private func hasActiveTransfer(with peer: Peer) -> Bool {
        if receivingMediaTransfers.contains(where: { !$0.isComplete && $0.senderID == peer.id }) { return true }
        if receivingFileTransfers.contains(where: { !$0.isComplete && $0.senderID == peer.id }) { return true }
        // A paused one waits for the peer to connect again, which it can't while
        // it counts as connected.
        return sends.isAnyMoving(to: peer)
    }

    /// Applies deferred disconnects for peers whose transfers have finished.
    /// Called on each keepalive tick and when a received transfer completes.
    func flushPendingDisconnects() {
        for (id, peer) in pendingDisconnects where !hasActiveTransfer(with: peer) {
            log.info("flushing deferred disconnect for \(peer.displayName, privacy: .private(mask: .hash))")
            pendingDisconnects.removeValue(forKey: id)
            peerDisconnected(peer)
        }
    }

    /// `peer` asks to connect or appeared again, so its old connection is over.
    /// A transfer it was in goes on over the new one.
    private func settlePendingDisconnect(of peer: Peer) {
        guard pendingDisconnects.removeValue(forKey: peer.id) != nil else { return }
        log.info("\(peer.displayName, privacy: .private(mask: .hash)) is back — dropping its old connection")
        lastPongReceived.removeValue(forKey: peer.id)
        pendingLostPeers.remove(peer.id)
        peerStates[peer] = .idle
    }

    /// Stops showing what was arriving from `peer`. The part that's here is
    /// kept, and the transfer goes on once the two are connected again.
    private func setAsideTransfers(from peer: Peer) {
        let ids = receivingMediaTransfers.filter { !$0.isComplete && $0.senderID == peer.id }.map(\.id)
            + receivingFileTransfers.filter { !$0.isComplete && $0.senderID == peer.id }.map(\.id)
        for id in ids {
            if service.setAside(transferID: id) { setAside(id, from: peer) } else { transferAbandoned(transferID: id, from: peer) }
        }
    }

    // MARK: - Reconnect toasts

    /// Shows the per-peer "NAME is connected" toast — for the receiving side of a reconnect.
    private func showReconnectedPeerToast(for peer: Peer) {
        toastCenter.show(id: "reconnectedPeer", duration: 3) {
            PeerToastCapsule(peer: peer, message: String(localized: "is connected", comment: "Follows a device name in a toast"))
        }
    }

    /// Shows the generic "Connections are restored" toast — for the initiating side.
    private func showConnectionsRestoredToast() {
        toastCenter.show(id: "connectionsRestored", duration: 3) {
            TextToastCapsule(text: String(localized: "Connections are restored"))
        }
    }

    public func disconnect(from peer: Peer) {
        let current = peerStates[peer] ?? .idle
        log.info("disconnect — peer=\(peer.displayName, privacy: .private(mask: .hash)) currentState=\(String(describing: current), privacy: .public)")
        guard let next = current.applying(.initiateDisconnection) else {
            log.warning("disconnect — invalid from state \(String(describing: current), privacy: .public)")
            return
        }
        haptics.light()
        manuallyDisconnectedPeers.insert(peer.id)
        withAnimation(.spring(duration: 0.4)) { peerStates[peer] = next }
        pendingDisconnects.removeValue(forKey: peer.id)
        setAsideTransfers(from: peer)
        log.debug("disconnect — state \(String(describing: current), privacy: .public) → \(String(describing: next), privacy: .public)")
        service.disconnect(from: peer)
    }

    public func acceptInvitation() {
        log.info("acceptInvitation — from=\(self.pendingInvitationFrom?.displayName ?? "nil", privacy: .private(mask: .hash))")
        guard let peer = pendingInvitationFrom else { return }
        haptics.light()
        // The receiving side never went through .connecting (they didn't initiate),
        // so the state machine doesn't apply here — set .connected directly.
        withAnimation { peerStates[peer] = .connected }
        usage?.count(.connected(.accepted))
        service.acceptInvitation(from: peer)
        requests.accepted(peer)
        pendingInvitationFrom = nil
    }

    public func declineInvitation() {
        log.info("declineInvitation — from=\(self.pendingInvitationFrom?.displayName ?? "nil", privacy: .private(mask: .hash))")
        if let peer = pendingInvitationFrom {
            service.declineInvitation(from: peer)
            requests.turnedDown(peer)
        }
        haptics.light()
        pendingInvitationFrom = nil
    }
}

// MARK: - PeerSessionEvents

extension SearchViewModel: PeerSessionEvents {
    public func peerDiscovered(_ peer: Peer) {
        log.info("didDiscover — \(peer.displayName, privacy: .private(mask: .hash)) deviceID=\(peer.deviceID?.uuidString ?? "nil", privacy: .private(mask: .hash))")
        // The service can report this device itself in edge cases (e.g. after
        // a service restart). Reject by UUID so we never show ourselves as a peer.
        guard peer.deviceID != deviceID else {
            log.warning("didDiscover — ignoring self-discovery for \(peer.displayName, privacy: .private(mask: .hash))")
            return
        }
        // If we deferred a peerLost for this peer, the peer came back — cancel the deferral.
        if pendingLostPeers.remove(peer.id) != nil { settlePendingDisconnect(of: peer) }
        presence.markSeen(peer, at: .now)
        // A visitor on the web page gives its name up to a device with the app.
        if browserAccess?.visitors.contains(where: { $0.displayName == peer.displayName }) == true {
            browserAccess?.yieldName(peer.displayName)
        }
        if let known = discoveredPeers.first(where: { $0 == peer }) {
            guard known.displayName != peer.displayName else { return }
            rename(known, to: peer)
        } else {
            withAnimation(.spring(duration: 0.35)) { discoveredPeers.append(peer) }
        }
        maybeAutoReconnect(to: peer)
        sendToChosenDevice()
    }

    /// The same device under a new name keeps its place and its connection.
    private func rename(_ old: Peer, to new: Peer) {
        guard let index = discoveredPeers.firstIndex(of: old) else { return }
        withAnimation(.spring(duration: 0.35)) {
            discoveredPeers[index] = new
            // Removed first: both have the same ID, and a dictionary would
            // keep the key it already has, with the old name.
            let state = peerStates.removeValue(forKey: old)
            peerStates[new] = state
        }
    }

    /// - Parameter isRetry: The connection just broke, so there's no waiting for
    ///   the other side to try.
    private func maybeAutoReconnect(to peer: Peer, isRetry: Bool = false) {
        guard let peerDeviceID = peer.deviceID,
              ConnectionPolicy.connectsByItself(to: peer, choice: settings.autoConnect, history: connectionHistory),
              (peerStates[peer] ?? .idle) == .idle,
              // The user is being asked about it, and nothing else may answer.
              !isAsking(peer),
              !manuallyDisconnectedPeers.contains(peer.id), !goodbyes.contains(peer.id) else { return }
        // A device that was just opened always asks: the other one may not have
        // noticed yet that it was gone. Otherwise one of the two does. If both
        // ask at once, the service keeps one of the two connections.
        guard isReturningFromBackground || isRecentlyLaunched || isRetry
                || deviceID.uuidString > peerDeviceID.uuidString else { return }

        log.info("peerDiscovered — scheduling auto-reconnect to \(peer.displayName, privacy: .private(mask: .hash))")
        Task {
            // Brief settle delay before inviting.
            try? await Task.sleep(for: .milliseconds(500))
            // Either side may have disconnected on purpose meanwhile, or it
            // asked in a way that needs the user's answer.
            guard discoveredPeers.contains(peer), (peerStates[peer] ?? .idle) == .idle, !isAsking(peer),
                  !manuallyDisconnectedPeers.contains(peer.id), !goodbyes.contains(peer.id) else { return }
            log.info("peerDiscovered — auto-reconnecting to \(peer.displayName, privacy: .private(mask: .hash))")
            initiateConnect(to: peer, isReconnect: true)
        }
    }

    public func peerLost(_ peer: Peer) {
        log.info("didLose — \(peer.displayName, privacy: .private(mask: .hash))")
        let state = peerStates[peer] ?? .idle
        // A transient lostPeer while the session is live must not wipe state.
        // Doing so allows peerDiscovered to re-trigger maybeAutoReconnect, which
        // sends a second invitation to an already-connected peer and disrupts the session.
        // Defer the discoveredPeers eviction to peerDisconnected instead.
        if state == .connecting || state == .connected {
            log.info("didLose — deferring eviction; peer is \(String(describing: state), privacy: .public) for \(peer.displayName, privacy: .private(mask: .hash))")
            pendingLostPeers.insert(peer.id)
            if state == .connected { checkConnection(to: peer) }
            return
        }
        withAnimation(.spring(duration: 0.35)) { evictPeer(peer) }
    }

    /// Most likely `peer` was closed. Writing to it brings that to light at
    /// once when its system refuses, and otherwise the missing answer does.
    private func checkConnection(to peer: Peer) {
        let asked = Date.now
        service.sendPing(to: peer)
        Task {
            try? await Task.sleep(for: Self.lostPeerGrace)
            guard pendingLostPeers.contains(peer.id), pendingDisconnects[peer.id] == nil,
                  peerStates[peer] == .connected, !hasActiveTransfer(with: peer),
                  lastPongReceived[peer.id].map({ $0 < asked }) ?? true else { return }
            log.info("didLose — no answer from \(peer.displayName, privacy: .private(mask: .hash))")
            service.disconnect(from: peer)
        }
    }

    /// A stranger proved who it is. It keeps its place on screen and whatever
    /// was going on with it.
    public func peerIdentified(_ peer: Peer, as known: Peer) {
        log.info("didIdentify")
        if let index = discoveredPeers.firstIndex(of: peer) {
            if discoveredPeers.contains(known) {
                discoveredPeers.remove(at: index)
            } else {
                placeIDs[known.id] = placeID(of: peer)
                discoveredPeers[index] = known
            }
        }
        if let state = peerStates.removeValue(forKey: peer), peerStates[known] ?? .idle == .idle { peerStates[known] = state }
        connectAttempts[known.id] = connectAttempts.removeValue(forKey: peer.id) ?? connectAttempts[known.id]
        for list in [\SearchViewModel.reconnectingPeers, \.recentlyLaunchedPeers, \.manuallyDisconnectedPeers, \.goodbyes, \.pendingLostPeers]
        where self[keyPath: list].remove(peer.id) != nil { self[keyPath: list].insert(known.id) }
        presence.rename(peer, to: known)
    }

    /// The ID its place on screen goes by, see `placeIDs`.
    func placeID(of peer: Peer) -> Peer.ID { placeIDs[peer.id] ?? peer.id }

    /// Removes `peer` from the list and forgets its state.
    private func evictPeer(_ peer: Peer) {
        discoveredPeers.removeAll { $0 == peer }
        peerStates.removeValue(forKey: peer)
        goodbyes.remove(peer.id)
        placeIDs[peer.id] = nil
        presence.forget(peer)
    }

    public func peerConnected(_ peer: Peer) {
        let preState = peerStates[peer]
        log.info("didConnect — \(peer.displayName, privacy: .private(mask: .hash)) currentState=\(String(describing: preState), privacy: .public)")

        // Only honour connection events for peers we explicitly interacted with.
        // If preState is nil or .idle the connection is unsolicited (e.g. an
        // auto-reconnect after returning from background). Accepting it would
        // silently restore the connected UI even though we reset on foreground.
        guard preState == .connecting || preState == .connected else {
            log.warning("didConnect — ignoring unsolicited connection from \(peer.displayName, privacy: .private(mask: .hash)) (state=\(String(describing: preState), privacy: .public))")
            return
        }

        lastPongReceived[peer.id] = .now
        goodbyes.remove(peer.id)
        // Both asked, and tapping the device answered its request.
        requests.remove(peer)
        if pendingInvitationFrom == peer { pendingInvitationFrom = nil }

        if preState == .connected {
            // Receiving side already set .connected in acceptInvitation.
            haptics.success()
            connectionHistory.record(peer: peer)
            devices.refresh()
            log.debug("didConnect — already connected (receiving side), history updated")
            sendToChosenDevice()
            return
        }
        guard let next = preState!.applying(.connectionAccepted) else { return }
        usage?.count(.connected(reconnectingPeers.contains(peer.id) ? .automatic : .asked))
        haptics.success()
        withAnimation { peerStates[peer] = next }
        connectionHistory.record(peer: peer)
        devices.refresh()
        log.debug("didConnect — state → \(String(describing: next), privacy: .public); history updated")
        if quickResendUseCase.connectionSucceeded(peer) {
            quickSendPeer = peer
        }
        sendToChosenDevice()

        if reconnectingPeers.remove(peer.id) != nil {
            if recentlyLaunchedPeers.remove(peer.id) != nil {
                showConnectionsRestoredToast()
            } else {
                // Already-running device that invited a returning peer: show their name.
                showReconnectedPeerToast(for: peer)
            }
        }
    }

    public func peerSaidGoodbye(_ peer: Peer) {
        log.info("didSayGoodbye — \(peer.displayName, privacy: .private(mask: .hash))")
        goodbyes.insert(peer.id)
        setAsideTransfers(from: peer)
    }

    public func peerIncompatible(_ peer: Peer, _ compatibility: PeerCompatibility) {
        log.info("didFindIncompatible — \(peer.displayName, privacy: .private(mask: .hash)) \(String(describing: compatibility), privacy: .public)")
        settlePendingDisconnect(of: peer)
        // Trying again by itself would only show this again.
        goodbyes.insert(peer.id)
        // Where this device asked, the end of the request is felt already.
        if peerStates[peer] != .connecting { haptics.heavy() }
        switch compatibility {
        case .compatible: break
        case .needsUpdateHere:
            let text = String(localized: "Update FileTransfer on this device to connect to \(peer.displayName)", comment: "The placeholder is a device name. The app here is too old for the one there")
            toastCenter.show(id: "incompatible", duration: 6) { WarningToastCapsule(text: text) }
        case .needsUpdateThere:
            toastCenter.show(id: "incompatible", duration: 6) {
                PeerToastCapsule(peer: peer, message: String(localized: "needs a newer version of FileTransfer to connect", comment: "Follows a device name in a toast: its app is too old for the one here"))
            }
        }
    }

    public func peerDisconnected(_ peer: Peer) {
        devices.trust.disconnected(peer)
        // A session drop mid-transfer is not a user-visible disconnect: the
        // data plane (HTTP upload in nsurlsessiond) keeps delivering after
        // the peer backgrounds and suspends. Keep them shown as connected and
        // defer the disconnect until the transfer finishes. A goodbye is one
        // that ends the transfer too.
        if (peerStates[peer] ?? .idle) == .connected, !goodbyes.contains(peer.id), hasActiveTransfer(with: peer) {
            log.info("didDisconnect — deferred, transfer in progress with \(peer.displayName, privacy: .private(mask: .hash))")
            pendingDisconnects[peer.id] = peer
            return
        }
        lastPongReceived.removeValue(forKey: peer.id)
        reconnectingPeers.remove(peer.id)
        recentlyLaunchedPeers.remove(peer.id)
        let wasLost = pendingLostPeers.remove(peer.id) != nil
        let current = peerStates[peer] ?? .idle
        let event: ConnectionEvent = (current == .connecting) ? .connectionDeclined : .peerDisconnected
        log.info("didDisconnect — \(peer.displayName, privacy: .private(mask: .hash)) currentState=\(String(describing: current), privacy: .public) event=\(String(describing: event), privacy: .public)")
        guard let next = current.applying(event) else {
            log.warning("didDisconnect — invalid transition from \(String(describing: current), privacy: .public)")
            return
        }
        withAnimation { peerStates[peer] = next }
        log.debug("didDisconnect — state → \(String(describing: next), privacy: .public)")

        // Remote-initiated disconnect from an established connection, or a
        // connection attempt that got declined — both are connection errors
        // from the user's perspective.
        if current == .connected || next == .rejected {
            haptics.heavy()
        }

        // Remote-initiated disconnect from an established connection.
        // When WE initiate, disconnect(from:) updates peerStates[peer] to a
        // non-.connected state before service.disconnect() is called, so by the
        // time this delegate fires current is already the post-transition value.
        if current == .connected {
            toastCenter.show(id: "disconnectedPeer", duration: 3) {
                PeerToastCapsule(peer: peer, message: String(localized: "disconnected", comment: "Follows a device name in a toast"))
            }
            disconnectQuestion?.removeAll { $0 == peer }
            if disconnectQuestion?.isEmpty == true { disconnectQuestion = nil }
            if !wasLost { reconnectSoon(to: peer) }
        }

        if next == .rejected || current == .connecting {
            connectionFailed(peer)
        }

        if next == .rejected {
            Task {
                try? await Task.sleep(for: .seconds(3))
                withAnimation(.spring(duration: 0.4)) {
                    if peerStates[peer] == .rejected { peerStates[peer] = .idle }
                }
                log.debug("didDisconnect — rejected state cleared for \(peer.displayName, privacy: .private(mask: .hash))")
            }
        }

        // If peerLost was deferred because the peer was connected/connecting at the time,
        // flush the eviction from discoveredPeers now that the session has actually dropped.
        if wasLost {
            withAnimation(.spring(duration: 0.35)) { evictPeer(peer) }
        }
    }

    /// The connection broke though `peer` is still nearby, e.g. since the Wi-Fi
    /// was gone for a moment.
    private func reconnectSoon(to peer: Peer) {
        Task {
            try? await Task.sleep(for: Self.reconnectDelay)
            guard let peer = discoveredPeers.first(where: { $0 == peer }) else { return }
            maybeAutoReconnect(to: peer, isRetry: true)
        }
    }

    public func invitationReceived(from peer: Peer) {
        settlePendingDisconnect(of: peer)
        log.info("didReceiveInvitation — from \(peer.displayName, privacy: .private(mask: .hash))")
        let inviteState = peerStates[peer] ?? .idle
        guard inviteState == .idle else {
            log.info("didReceiveInvitation — declining; already \(String(describing: inviteState), privacy: .public) for \(peer.displayName, privacy: .private(mask: .hash))")
            service.declineInvitation(from: peer)
            return
        }
        // It may know us without marking the request, e.g. after losing its history.
        if ConnectionPolicy.letsIn(peer, choice: settings.autoConnect, history: connectionHistory) {
            acceptKnownDevice(peer)
            return
        }
        askToAccept(peer)
    }

    /// The user is being asked about it, or will be.
    private func isAsking(_ peer: Peer) -> Bool { pendingInvitationFrom == peer || requests.waiting.contains(peer) }

    private func showNextRequest() {
        requestPause?.cancel()
        requestPause = Task {
            try? await Task.sleep(for: ConnectionRequestQueue.pause)
            guard !Task.isCancelled else { return }
            requestPause = nil
            guard pendingInvitationFrom == nil, let peer = requests.next() else { return }
            pendingInvitationFrom = peer
            haptics.warning()
        }
    }

    /// Shows the accept/decline prompt, once it's this device's turn.
    private func askToAccept(_ peer: Peer) {
        switch requests.add(peer, shown: pendingInvitationFrom, isPausing: requestPause != nil) {
        case .show:
            pendingInvitationFrom = peer
            haptics.warning()
        case .wait:
            log.info("askToAccept — another request is on screen")
        case .refuse:
            log.warning("askToAccept — too many requests; declining")
            service.declineInvitation(from: peer)
            return
        }
        let requestID = UUID()
        requestIDs[peer.id] = requestID

        // Auto-dismiss the alert once the request times out so the alert
        // does not linger forever. Show a brief banner so the user knows why it disappeared.
        Task {
            try? await Task.sleep(for: requestTimeout)
            guard requestIDs[peer.id] == requestID, isAsking(peer) else { return }
            await requestRanOut(peer)
        }
    }

    /// Nobody answered. That's no refusal: the person may just not be there.
    // Internal so tests don't have to wait for it.
    func requestRanOut(_ peer: Peer) async {
        requests.remove(peer)
        guard pendingInvitationFrom == peer else { return service.declineInvitation(from: peer) }
        log.info("didReceiveInvitation — timeout; auto-dismissing alert for \(peer.displayName, privacy: .private(mask: .hash))")
        withAnimation {
            pendingInvitationFrom = nil
            expiredInvitationFrom = peer
        }
        try? await Task.sleep(for: .seconds(4))
        withAnimation { expiredInvitationFrom = nil }
    }

    public func reconnectInvitationReceived(from peer: Peer) {
        settlePendingDisconnect(of: peer)
        log.info("reconnectInvitationReceived — from \(peer.displayName, privacy: .private(mask: .hash))")
        let reconnectState = peerStates[peer] ?? .idle
        guard reconnectState == .idle else {
            log.info("reconnectInvitationReceived — declining; already \(String(describing: reconnectState), privacy: .public) for \(peer.displayName, privacy: .private(mask: .hash))")
            service.declineInvitation(from: peer)
            return
        }
        // With auto-connect off, don't silently accept — let the user decide.
        guard ConnectionPolicy.letsIn(peer, choice: settings.autoConnect, history: connectionHistory) else {
            log.info("reconnectInvitationReceived — auto-connect off or peer not in history, asking about \(peer.displayName, privacy: .private(mask: .hash))")
            askToAccept(peer)
            return
        }
        acceptKnownDevice(peer)
    }

    /// Lets in a device we've connected to before, without a prompt.
    private func acceptKnownDevice(_ peer: Peer) {
        log.info("acceptKnownDevice — \(peer.displayName, privacy: .private(mask: .hash))")
        withAnimation { peerStates[peer] = .connected }
        usage?.count(.connected(.automatic))
        service.acceptInvitation(from: peer)
        if isRecentlyLaunched {
            showConnectionsRestoredToast()
        } else {
            showReconnectedPeerToast(for: peer)
        }
    }

    public func invitationCancelled(by peer: Peer) {
        log.info("invitationCancelled — by \(peer.displayName, privacy: .private(mask: .hash))")
        requests.remove(peer)
        guard pendingInvitationFrom == peer else { return }
        pendingInvitationFrom = nil
        toastCenter.show(id: "cancelledRequest", duration: 4) {
            PeerToastCapsule(peer: peer, message: String(localized: "canceled the request", comment: "Follows a device name in a toast: it no longer asks to connect"))
        }
    }

    // MARK: - Trusted devices

    /// A browser has no key to compare.
    func canTrust(_ peer: Peer) -> Bool {
        TransferFeatureFlags.trustedDevices
            && peerStates[peer] == .connected && !isBrowserVisitor(peer) && !devices.isTrusted(peer)
    }

    public func keysCompared(with peer: Peer, code: String) {
        guard peerStates[peer] == .connected else { return }
        // Asked by a version that has it.
        guard TransferFeatureFlags.trustedDevices else { return service.answerComparison(false, to: peer) }
        haptics.warning()
        devices.trust.codeArrived(code, from: peer)
    }

    public func comparisonAnswered(_ matches: Bool, by peer: Peer) { devices.trust.answered(matches, by: peer) }

    func confirmTrust() {
        haptics.light()
        devices.trust.confirm()
    }

    private func trustEnded(with peer: Peer, _ outcome: TrustDeviceUseCase.Outcome) {
        log.info("trustEnded — \(String(describing: outcome), privacy: .public)")
        devices.refresh()
        let message: String
        switch outcome {
        case .trusted:
            haptics.success()
            message = String(localized: "is trusted now", comment: "Follows a device name in a toast: the codes on both screens were the same")
        case .refused:
            haptics.heavy()
            message = String(localized: "was not trusted", comment: "Follows a device name in a toast: comparing the codes was canceled there")
        case .unanswered:
            haptics.heavy()
            message = String(localized: "needs the newest version of FileTransfer for this", comment: "Follows a device name in a toast: its app is too old to compare codes")
        }
        toastCenter.show(id: "trust", duration: 4) { PeerToastCapsule(peer: peer, message: message) }
    }

    func forget(_ record: ConnectionRecord) {
        if let peer = connectedPeers.first(where: { $0.deviceID == record.deviceID }) { disconnect(from: peer) }
        // It may be away, and could otherwise finish what it was sending.
        service.forget(Peer(displayName: record.displayName, deviceID: record.deviceID))
        devices.forget(record.deviceID)
    }

    public func peerPinged(_ peer: Peer) {
        service.sendPong(to: peer)
    }

    public func peerPonged(_ peer: Peer) {
        lastPongReceived[peer.id] = .now
    }

    public func messageReceived(_ message: TransferMessage) {
        log.debug("didReceive — from \(message.senderName, privacy: .private(mask: .hash)): \(message.text, privacy: .private)")
        haptics.success()
        receivedMessage = message
        let (emoji, name) = Peer.parseDisplayName(message.senderName)
        receivedHistory.received(TransferRecord(
            id: message.id,
            peerEmoji: emoji,
            peerName: name,
            direction: .received,
            type: .text,
            detail: message.text
        ))
    }

    public func mediaTransferStarted(transferID: String, totalCount: Int, from peer: Peer) {
        guard !receivingMediaTransfers.contains(where: { $0.id == transferID }),
              !abandonedTransferIDs.contains(transferID) else { return }
        lastReceiveActivity[transferID] = .now
        receivingMediaTransfers.append(IncomingMediaTransfer(
            id: transferID, senderName: peer.displayName, senderID: peer.id, totalCount: totalCount
        ))
    }

    public func contactReceived(data: Data, from peer: Peer) {
        // Nobody sends contacts while it's off, except to try something.
        guard TransferFeatureFlags.contactSharing else { return }
        guard let rawContacts = try? CNContactVCardSerialization.contacts(with: data) else { return }

        let contactItems = rawContacts.map { contact in
            let displayName = CNContactFormatter.string(from: contact, style: .fullName) ?? String(localized: "Unknown")
            let phones = contact.phoneNumbers.map { $0.value.stringValue }
            let emails = contact.emailAddresses.map { $0.value as String }
            let photo = contact.isKeyAvailable(CNContactImageDataKey) ? contact.imageData : nil
            return ContactItem(displayName: displayName, phoneNumbers: phones, emailAddresses: emails, photoData: photo)
        }

        let (emoji, name) = Peer.parseDisplayName(peer.displayName)
        let detail = contactItems.count == 1 ? contactItems[0].displayName : String(localized: "\(contactItems.count) contacts")
        let contactInfos = contactItems.map {
            ContactInfo(name: $0.displayName, phone: $0.phoneNumbers.first, photoData: $0.photoData)
        }
        let record = TransferRecord(
            peerEmoji: emoji, peerName: name,
            direction: .received, type: .contact, detail: detail,
            contacts: contactInfos
        )
        receivedHistory.received(record)
        haptics.success()

        receivedContact = ReceivedContactTransfer(
            id: record.id,
            senderName: peer.displayName,
            contacts: contactItems,
            vCardData: data
        )
    }

    public func mediaItemReceived(
        transferID: String, index: Int, totalCount: Int,
        at url: URL, kind: MediaFileKind, fileName: String?,
        from peer: Peer
    ) {
        guard !abandonedTransferIDs.contains(transferID) else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        mediaTransferStarted(transferID: transferID, totalCount: totalCount, from: peer)
        guard let place = receivingMediaTransfers.firstIndex(where: { $0.id == transferID }) else { return }
        itemArrived("\(transferID)/\(index)/\(kind.rawValue)", of: transferID)
        receivingMediaTransfers[place].add(url: url, at: index, kind: kind, fileName: fileName)

        let transfer = receivingMediaTransfers[place]
        guard transfer.isComplete else { return }
        let items = transfer.buildItems(transferID: transferID)
        finishReceiving(items, from: transfer.senderName, after: .seconds(1.2)) { [weak self] in
            self?.receivingMediaTransfers.removeAll { $0.id == transferID }
        }
    }

    /// Shows received photos and adds them to the history.
    /// - Parameter delay: how long the finished progress toast stays up.
    private func finishReceiving(
        _ items: [ReceivedMediaItem], from senderName: String, after delay: Duration = .zero, onShown: @escaping () -> Void = {}
    ) {
        let (emoji, name) = Peer.parseDisplayName(senderName)
        let detail = items.count == 1
            ? (items[0].fileName ?? String(localized: "\(1) photos"))
            : String(localized: "\(items.count) photos")
        let recordID = UUID()
        let srcURLs = items.map(\.fileURL)

        Task { @MainActor [weak self] in
            guard let self else { return }
            // Cache runs concurrently with the toast delay.
            // fileName already includes the extension (e.g. "IMG_1234.heic").
            let mediaNames: [String?] = items.map(\.fileName)
            async let bytes = attachmentCache.fileBytes(for: srcURLs)
            async let cachedURLs = attachmentCache.cache(srcURLs, names: mediaNames, forRecord: recordID)
            if delay > .zero { try? await Task.sleep(for: delay) }
            let urls = await cachedURLs
            let totalBytes = await bytes
            onShown()
            flushPendingDisconnects()
            haptics.success()
            let record = TransferRecord(
                id: recordID,
                peerEmoji: emoji,
                peerName: name,
                direction: .received,
                type: .photo,
                detail: detail,
                attachmentURLs: urls,
                fileBytes: totalBytes > 0 ? totalBytes : nil
            )
            receivedHistory.received(record)
            transferEnded(successfully: true)
            showReceived { [weak self] in
                self?.receivedMedia = ReceivedMediaTransfer(senderName: senderName, items: items, record: record)
            }
        }
    }

    public func fileTransferStarted(transferID: String, totalCount: Int, from peer: Peer) {
        guard !receivingFileTransfers.contains(where: { $0.id == transferID }),
              !abandonedTransferIDs.contains(transferID) else { return }
        lastReceiveActivity[transferID] = .now
        receivingFileTransfers.append(IncomingFileTransfer(
            id: transferID, senderName: peer.displayName, senderID: peer.id, totalCount: totalCount
        ))
    }

    public func fileItemReceived(
        transferID: String, index: Int, totalCount: Int,
        at url: URL, name: String,
        from peer: Peer
    ) {
        guard !abandonedTransferIDs.contains(transferID) else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        fileTransferStarted(transferID: transferID, totalCount: totalCount, from: peer)
        guard let place = receivingFileTransfers.firstIndex(where: { $0.id == transferID }) else { return }
        itemArrived("\(transferID)/\(index)/\(MediaFileKind.regular.rawValue)", of: transferID)
        receivingFileTransfers[place].add(ReceivedFile(url: url, name: name), at: index)

        let transfer = receivingFileTransfers[place]
        guard transfer.isComplete else { return }
        finishReceiving(transfer.orderedFiles, from: transfer.senderName, after: .seconds(1.2)) { [weak self] in
            self?.receivingFileTransfers.removeAll { $0.id == transferID }
        }
    }

    /// Shows received files and adds them to the history — see the one for photos.
    private func finishReceiving(
        _ files: [ReceivedFile], from senderName: String, after delay: Duration = .zero, onShown: @escaping () -> Void = {}
    ) {
        let (emoji, peerName) = Peer.parseDisplayName(senderName)
        let detail = files.count == 1 ? files[0].name
            : files.contains(where: \.url.isDirectory) ? String(localized: "\(files.count) items") : String(localized: "\(files.count) files")
        let recordID = UUID()
        let srcURLs = files.map(\.url)

        Task { @MainActor [weak self] in
            guard let self else { return }
            // files[i].name is the original filename sent by the peer.
            let fileNames: [String?] = files.map { $0.name }
            async let bytes = attachmentCache.fileBytes(for: srcURLs)
            async let cachedURLs = attachmentCache.cache(srcURLs, names: fileNames, forRecord: recordID)
            if delay > .zero { try? await Task.sleep(for: delay) }
            let urls = await cachedURLs
            let totalBytes = await bytes
            onShown()
            flushPendingDisconnects()
            haptics.success()
            let record = TransferRecord(
                id: recordID,
                peerEmoji: emoji,
                peerName: peerName,
                direction: .received,
                type: .file,
                detail: detail,
                attachmentURLs: urls,
                fileBytes: totalBytes > 0 ? totalBytes : nil
            )
            receivedHistory.received(record)
            transferEnded(successfully: true)
            showReceived { [weak self] in
                self?.receivedFiles = ReceivedFileTransfer(senderName: senderName, files: files, record: record)
            }
        }
    }

    // MARK: - Arriving

    /// What the receiving toast shows: every transfer that's on.
    var receivingProgress: ReceivingProgress? {
        let media = receivingMediaTransfers.map(\.receivingProgress)
        let files = receivingFileTransfers.map(\.receivingProgress)
        return (media + files).map { progress in
            var progress = progress
            progress.percent = arrivingItems[progress.id].map { Int($0.values.reduce(0, +) / Double($0.count) * 100) }
            return progress
        }.combined
    }

    public func itemProgressed(transferID: String, itemKey: String, fraction: Double) {
        // A last report can come after the item itself.
        guard receivingMediaTransfers.contains(where: { $0.id == transferID && !$0.isComplete })
            || receivingFileTransfers.contains(where: { $0.id == transferID && !$0.isComplete }) else { return }
        lastReceiveActivity[transferID] = .now
        arrivingItems[transferID, default: [:]][itemKey] = fraction
    }

    private func itemArrived(_ itemKey: String, of transferID: String) {
        lastReceiveActivity[transferID] = .now
        arrivingItems[transferID]?[itemKey] = nil
        if arrivingItems[transferID]?.isEmpty == true { arrivingItems[transferID] = nil }
    }

    /// One alert at a time: a transfer that arrives while another one's is open
    /// waits for it to be closed.
    private func showReceived(_ show: @escaping () -> Void) {
        if receivedMedia == nil, receivedFiles == nil { show() } else { waitingToShow.append(show) }
    }

    private func showNextReceived() {
        guard !waitingToShow.isEmpty else { return }
        Task {
            // Lets the closed one leave the screen.
            try? await Task.sleep(for: .milliseconds(400))
            guard receivedMedia == nil, receivedFiles == nil, !waitingToShow.isEmpty else { return }
            waitingToShow.removeFirst()()
        }
    }

    // MARK: - Rating

    private func transferEnded(successfully: Bool) {
        if successfully {
            rating?.succeeded { [weak self] in self?.isQuiet ?? false }
        } else {
            rating?.failed()
        }
    }

    /// Nothing is being sent, received, shown or asked.
    public var isQuiet: Bool {
        sends.all.isEmpty && outgoingContactTransfer == nil
            && receivingMediaTransfers.isEmpty && receivingFileTransfers.isEmpty
            && browserAccess?.receivingProgress == nil
            && receivedMessage == nil && receivedMedia == nil && receivedFiles == nil && receivedContact == nil
            && waitingToShow.isEmpty
            && pendingInvitationFrom == nil && pendingPasteboardShare == nil && pendingSharedItems == nil
            && isScreenClear()
    }

    // MARK: - Unfinished sends

    /// The device is back and lacks some of what was sent before the app was
    /// closed. Goes on by itself; Cancel is on screen.
    public func unfinishedSendsFound(to peer: Peer) {
        log.info("going on with unfinished sends")
        sendFileUseCase.resumeUnfinished(to: peer)
    }

    // MARK: - Interrupted transfers

    /// Takes unfinished incoming batches off the screen that nothing has arrived
    /// for in `receiveStallTimeout`. What arrived is kept when the batch can go
    /// on; otherwise the sender gave up while its "abandoned" message couldn't
    /// reach us, e.g. while we were suspended.
    func dropStalledReception(now: Date) {
        let pending = receivingMediaTransfers.filter { !$0.isComplete }.map { (id: $0.id, sender: $0.senderName, senderID: $0.senderID) }
            + receivingFileTransfers.filter { !$0.isComplete }.map { (id: $0.id, sender: $0.senderName, senderID: $0.senderID) }
        for (id, sender, senderID) in pending {
            guard !service.isReceiving, let last = lastReceiveActivity[id] else {
                lastReceiveActivity[id] = now
                continue
            }
            // By ID: another device can have the same name.
            let isCutOff = senderID.map { pendingDisconnects[$0] != nil } ?? false
            let timeout = isCutOff ? Self.receiveStallTimeoutWithoutConnection : Self.receiveStallTimeout
            guard now.timeIntervalSince(last) > timeout else { continue }
            log.warning("incoming transfer \(id, privacy: .public) stalled")
            let peer = Peer(displayName: sender)
            if service.setAside(transferID: id) { setAside(id, from: peer) } else { transferAbandoned(transferID: id, from: peer) }
        }
    }

    private func setAside(_ transferID: String, from peer: Peer) {
        // The service has them too, and hands them over again.
        for url in forgetIncoming(transferID) ?? [] { try? FileManager.default.removeItem(at: url) }
        flushPendingDisconnects()
        toastCenter.show(id: "transferPaused", duration: 4) {
            PeerToastCapsule(peer: peer, message: String(localized: "paused sending", comment: "Follows a device name in a toast: an incoming transfer was interrupted and can go on later"))
        }
    }

    /// Takes an unfinished batch out and returns the files that arrived of it.
    /// Nil when there's none.
    private func forgetIncoming(_ transferID: String) -> [URL]? {
        lastReceiveActivity[transferID] = nil
        arrivingItems[transferID] = nil
        if let place = receivingMediaTransfers.firstIndex(where: { $0.id == transferID && !$0.isComplete }) {
            return receivingMediaTransfers.remove(at: place).receivedURLs
        }
        if let place = receivingFileTransfers.firstIndex(where: { $0.id == transferID && !$0.isComplete }) {
            return receivingFileTransfers.remove(at: place).receivedURLs
        }
        return nil
    }

    public func transferAbandoned(transferID: String, from peer: Peer) {
        abandonedTransferIDs.insert(transferID)
        // Nothing of it arrived yet, or it already completed.
        guard let dropped = forgetIncoming(transferID) else { return }
        log.info("transfer \(transferID, privacy: .public) abandoned by \(peer.displayName, privacy: .private(mask: .hash)) — dropping \(dropped.count) item(s)")
        for url in dropped { try? FileManager.default.removeItem(at: url) }
        flushPendingDisconnects()
        transferEnded(successfully: false)
        haptics.warning()
        toastCenter.show(id: "transferAbandoned", duration: 3) {
            PeerToastCapsule(peer: peer, message: String(localized: "stopped sending", comment: "Follows a device name in a toast: the sender cancelled or couldn't finish a transfer"))
        }
    }
}

// MARK: - Browser visitors

extension SearchViewModel: BrowserAccessEvents {
    public var namesInUse: Set<String> {
        Set(discoveredPeers.map(\.displayName)).union(connectionHistory.allRecords().map(\.displayName))
    }

    /// Whether `peer` is someone on the web page rather than a device with the app.
    func isBrowserVisitor(_ peer: Peer) -> Bool {
        browserAccess?.visitors.contains { $0.peer == peer } ?? false
    }

    /// What a tap on a device's bubble does. A visitor's only leads to the
    /// Browser access sheet: once disconnected, it can't come back by itself.
    func select(_ peer: Peer) {
        if isBrowserVisitor(peer) {
            browserAccess?.openSheet()
        } else if peerStates[peer] == .connected {
            askToDisconnect(from: [peer])
        } else {
            connect(to: peer)
        }
    }

    public func visitorJoined(_ visitor: BrowserVisitor, isReturning: Bool) {
        log.info("visitorJoined — \(visitor.displayName, privacy: .private(mask: .hash)) returning=\(isReturning)")
        // Scanning the code was the consent: there's no request to confirm.
        withAnimation(.spring(duration: 0.35)) {
            if !discoveredPeers.contains(visitor.peer) { discoveredPeers.append(visitor.peer) }
            peerStates[visitor.peer] = .connected
        }
        guard !isReturning else { return }
        usage?.count(.browserJoined(system: visitor.browser.system))
        haptics.success()
        let message = visitor.browser.browser.map {
            String(localized: "joined from \($0)", comment: "Follows a device name in a toast; the placeholder is a browser, e.g. Chrome")
        } ?? String(localized: "joined from a browser", comment: "Follows a device name in a toast")
        toastCenter.show(id: "visitorJoined", duration: 3) { PeerToastCapsule(peer: visitor.peer, message: message) }
    }

    public func visitorLeft(_ visitor: BrowserVisitor) {
        log.info("visitorLeft — \(visitor.displayName, privacy: .private(mask: .hash))")
        // Already changed when the user disconnected it here.
        let isUnexpected = peerStates[visitor.peer] == .connected && browserAccess?.isOn == true
        lastPongReceived.removeValue(forKey: visitor.peer.id)
        withAnimation(.spring(duration: 0.35)) { evictPeer(visitor.peer) }
        guard isUnexpected else { return }
        toastCenter.show(id: "disconnectedPeer", duration: 3) {
            PeerToastCapsule(peer: visitor.peer, message: String(localized: "disconnected", comment: "Follows a device name in a toast"))
        }
    }

    public func visitorRenamed(from old: BrowserVisitor, to new: BrowserVisitor) {
        rename(old.peer, to: new.peer)
    }

    public func visitorSent(text: String, from visitor: BrowserVisitor) {
        messageReceived(TransferMessage(senderName: visitor.displayName, text: text))
    }

    public func visitorSent(_ files: [BrowserUploadedFile], asPhotos: Bool, from visitor: BrowserVisitor) {
        if asPhotos {
            finishReceiving(files.map {
                ReceivedMediaItem(
                    fileURL: $0.url, isVideo: videoExtensions.contains($0.url.pathExtension.lowercased()),
                    livePhotoVideoURL: nil, fileName: $0.name
                )
            }, from: visitor.displayName)
        } else {
            finishReceiving(files.map { ReceivedFile(url: $0.url, name: $0.name) }, from: visitor.displayName)
        }
    }
}
