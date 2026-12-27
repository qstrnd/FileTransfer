#if DEBUG
import AdsFeature
import CoreSystemInterfaces
import CoreUtilities
import DataExchange
import Domain
import FeedbackFeature
import Foundation
import HowItWorksFeature
import Observation
import ShareHandoff
import Storage
import SwiftData
import TransferFeature
import UIKit

/// Everything one scenario runs on: the scripted device service, an in-memory
/// history seeded with sample transfers, and quiet stand-ins for haptics,
/// network checks and the ad store. Builds the Search screen's view model and
/// then plays the scenario's script on it.
///
/// Shared by the app (`-FTScenario`, for UI tests and App Store screenshots)
/// and by the unit-test snapshot suite, so both show exactly the same states.
@MainActor
@Observable
final class ScenarioWorld {
    let scenario: AppScenario
    let service: ScenarioNearbyService
    let browserAccess = ScenarioBrowserAccessGate()
    let historyStore: TransferHistoryStore
    let connectionHistory = InMemoryConnectionHistoryStore()
    let profileStore: ScenarioProfileStore
    /// A made-up ad in the `advertisement` scenario, nothing in the others.
    let adBanner: AdBannerViewModel
    /// Settings (retention, auto-connect) in their own suite, reset each run,
    /// so the user's real settings never leak in or get changed.
    let settingsDefaults: UserDefaults
    /// The share extension's inbox, in a temporary folder instead of the App
    /// Group, so a real pending share never shows.
    let shareInbox: AppGroupShareHandoffStore
    /// True once the script has played and the screen shows its final state.
    /// Onboarding has no script, so it's settled from the start.
    private(set) var isSettled = false

    init(scenario: AppScenario) {
        self.scenario = scenario
        service = ScenarioNearbyService(scenario: scenario)
        adBanner = AdBannerViewModel(
            gate: ScenarioAdRemovalGate(adFree: ![.advertisement, .storyPermissions, .permissions].contains(scenario.id)),
            ads: ScenarioAdGate(consent: scenario.id == .permissions ? .canChange : .notNeeded)
        )
        let container = try! ModelContainer(
            for: TransferItem.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        historyStore = TransferHistoryStore(context: ModelContext(container))
        profileStore = ScenarioProfileStore(profile: scenario.me.map { UserProfile(emoji: $0.emoji, name: $0.name) })
        let suite = "FileTransfer.Scenario"
        UserDefaults().removePersistentDomain(forName: suite)
        settingsDefaults = UserDefaults(suiteName: suite)!
        // Only the script connects devices.
        settingsDefaults.set(AutoConnect.off.rawValue, forKey: SettingsMenuViewModel.autoConnectKey)
        let shared = ScenarioFiles.folder("shared")
        shareInbox = AppGroupShareHandoffStore(
            root: shared.appendingPathComponent("inbox", isDirectory: true),
            claimRoot: shared.appendingPathComponent("claimed", isDirectory: true)
        )
        seedHistory()
        if let index = scenario.lastRecipient {
            connectionHistory.recordSend(to: [scenario.peers[index]])
        }
        for index in scenario.trusted {
            let peer = scenario.peers[index]
            connectionHistory.record(peer: peer, connectedAt: .now - 73 * 60 * 60)
            _ = connectionHistory.trust(peer)
        }
        isSettled = scenario.me == nil
    }

    func makeSearchViewModel(emoji: String, name: String, onBack: @escaping () -> Void) -> SearchViewModel {
        SearchViewModel(
            emoji: emoji,
            name: name,
            deviceID: UUID(uuidString: "5CE2A210-0000-4000-8000-000000000000")!,
            service: service,
            localNetworkAccessGate: ScenarioLocalNetworkAccessGate(),
            networkPathMonitor: ScenarioNetworkPathMonitor(),
            connectionHistory: connectionHistory,
            historyStore: historyStore,
            attachmentCache: TransferAttachmentCache(),
            haptics: ScenarioHaptics(),
            settingsDefaults: settingsDefaults,
            shareInbox: shareInbox,
            browserAccessGate: browserAccess,
            usage: ScenarioUsageGate(),
            onBack: onBack
        )
    }

    /// Plays the script once the screen has started its session: connects
    /// the scenario's devices, then runs its events.
    func play(on viewModel: SearchViewModel) async {
        await service.waitUntilStarted()
        let peers = scenario.peers
        for index in scenario.connected {
            viewModel.connect(to: peers[index])
        }
        await waitUntil { viewModel.connectedPeers.count >= self.scenario.connected.count }

        for event in scenario.events {
            switch event {
            case .message(let from, let text):
                service.deliverMessage(text, from: peers[from])
            case .photos(let from, let count):
                let folder = ScenarioFiles.folder("incoming")
                service.deliverPhotos(ScenarioFiles.photos(count, in: folder, startingAt: 2), from: peers[from])
            case .folder(let name, let from):
                service.deliverFolder(
                    ScenarioFiles.trip(named: name, itinerary: Self.itinerary, in: ScenarioFiles.folder("incoming")), from: peers[from])
            case .invitation(let from):
                service.deliverInvitation(from: peers[from])
            case .sendPhotosByShortcut(let count, let to):
                service.unanswered.insert(peers[to].id)
                sharePhotos(count, for: ShareRecipient(deviceID: peers[to].deviceID!, displayName: peers[to].displayName))
                viewModel.refreshSharedItems()
            case .askToDisconnect(let from):
                viewModel.askToDisconnect(from: [peers[from]])
            case .openKnownDevices:
                viewModel.devices.isOpen = true
            case .request(let to):
                service.unanswered.insert(peers[to].id)
                viewModel.connect(to: peers[to])
            case .sendPhotos(let count):
                let folder = ScenarioFiles.folder("outgoing")
                let items = ScenarioFiles.photos(count, in: folder).map {
                    MediaItem(fileURL: $0, livePhotoVideoURL: nil, fileName: $0.deletingPathExtension().lastPathComponent)
                }
                let count = historyStore.records.count
                viewModel.sendMedia(items)
                await waitUntil { historyStore.records.count > count }
            case .sendFile(let name, let to):
                let url = ScenarioFiles.folder("outgoing").appending(path: name)
                try? Data(name.utf8).write(to: url)
                // The next send's row must come after this one's.
                let count = historyStore.records.count
                viewModel.sendFiles([url], to: peers[to])
                await waitUntil { historyStore.records.count > count }
            case .turnHistoryOff:
                viewModel.settings.historyRetention = .disabled
            case .quickResend:
                viewModel.quickResend()
                await waitUntil { viewModel.quickSendPeer != nil }
            case .sharePhotos(let count):
                sharePhotos(count)
                viewModel.refreshSharedItems()
            case .browserVisitor(let emoji, let browser):
                browserAccess.turnOn()
                let language = Bundle.main.preferredLocalizations.first ?? "en"
                browserAccess.join(emoji: emoji, name: NameGenerator.names(for: emoji, language: language).first ?? emoji, browser: browser)
            case .browserAccess:
                viewModel.browserAccess?.openSheet()
            case .openLatestTransfer:
                viewModel.opensLatestTransfer = true
            }
        }
        isSettled = true
    }

    /// Leaves photos in the inbox the way the share extension does.
    private func sharePhotos(_ count: Int, for recipient: ShareRecipient? = nil) {
        let id = UUID()
        guard let folder = try? shareInbox.makeFolder(id: id) else { return }
        let photos = ScenarioFiles.photos(count, in: folder)
        try? shareInbox.commit(ShareHandoffManifest(
            id: id, createdAt: .now,
            items: photos.map { .image($0.lastPathComponent) }, recipient: recipient
        ))
    }

    /// Yields until `condition` holds, for at most `maxPolls` short sleeps.
    /// Counts polls rather than measuring time (see AGENTS.md, Tests & CI).
    private func waitUntil(maxPolls: Int = 300, _ condition: () -> Bool) async {
        var polls = 0
        while !condition(), polls < maxPolls {
            polls += 1
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    // MARK: - History

    private func seedHistory() {
        guard !scenario.history.isEmpty else { return }
        let folder = ScenarioFiles.folder("history")
        var photoIndex = 0
        // Oldest first: the store lists the newest on top.
        for seed in scenario.history.sorted(by: { $0.minutesAgo > $1.minutesAgo }) {
            let peer = scenario.peers[seed.peer]
            let date = Date.now.addingTimeInterval(-Double(seed.minutesAgo) * 60)
            let record: TransferRecord
            switch seed.kind {
            case .text(let text):
                record = TransferRecord(peers: [peer], date: date, direction: seed.direction, type: .text, detail: text)
            case .photos(let count):
                let urls = ScenarioFiles.photos(count, in: folder, startingAt: photoIndex)
                photoIndex += count
                record = TransferRecord(
                    peers: [peer], date: date, direction: seed.direction, type: .photo,
                    detail: String(localized: "\(count) photos"), attachmentURLs: urls,
                    fileBytes: Self.bytes(of: urls)
                )
            case .file(let name):
                let url = ScenarioFiles.document(named: name, in: folder)
                record = TransferRecord(
                    peers: [peer], date: date, direction: seed.direction, type: .file,
                    detail: name, attachmentURLs: [url], fileBytes: Self.bytes(of: [url])
                )
            case .folder(let name):
                let url = ScenarioFiles.trip(named: name, itinerary: Self.itinerary, in: folder)
                record = TransferRecord(
                    peers: [peer], date: date, direction: seed.direction, type: .file,
                    detail: name, attachmentURLs: [url], fileBytes: url.sizeOnDisk
                )
            case .mixed(let count, let name):
                var urls = ScenarioFiles.photos(count, in: folder, startingAt: photoIndex)
                photoIndex += count
                urls.insert(ScenarioFiles.document(named: name, in: folder), at: min(2, count))
                record = TransferRecord(
                    peers: [peer], date: date, direction: seed.direction, type: .file,
                    detail: name, attachmentURLs: urls, fileBytes: Self.bytes(of: urls)
                )
            }
            historyStore.add(record)
        }
    }

    private static var itinerary: String {
        SampleText(language: Bundle.main.preferredLocalizations.first ?? "en").itineraryFile
    }

    private static func bytes(of urls: [URL]) -> Int64 {
        urls.reduce(0) { sum, url in
            sum + Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
    }
}

// MARK: - Quiet stand-ins

final class ScenarioProfileStore: UserProfileStore {
    private(set) var savedProfile: UserProfile?
    init(profile: UserProfile?) { savedProfile = profile }
    func save(_ profile: UserProfile) { savedProfile = profile }
}

/// Seen, so the coordinator opens no story by itself: scenarios say which
/// chapter to show.
final class ScenarioHowItWorksStore: HowItWorksStore {
    let hasSeenStory = true
    func markStorySeen() {}
}

/// Asks nothing: the question stays open.
final class ScenarioTrackingPermissionGate: TrackingPermissionGate {
    let answer = PermissionAnswer.notAsked
    func ask() async -> PermissionAnswer { .on }
}

/// Local network access is always granted, so no warning banner shows.
final class ScenarioLocalNetworkAccessGate: LocalNetworkAccessGate {
    func check(timeout: TimeInterval, onResult: @escaping (Bool) -> Void) { onResult(true) }
    func stop() {}
}

/// Takes the feedback, or has no room for it, and sends it nowhere.
struct ScenarioFeedbackGate: FeedbackGate {
    var isFull = false

    func send(_ feedback: Feedback) async throws(FeedbackError) -> TimeInterval {
        if isFull { throw .full }
        return FeedbackDraft.pause
    }
}

/// The draft a scenario starts with. Nothing is kept.
struct ScenarioFeedbackDraftStore: FeedbackDraftStore {
    let scenario: AppScenario

    func load() -> FeedbackDraft {
        let text = SampleText(language: Bundle.main.preferredLocalizations.first ?? "en")
        switch scenario.id {
        case .feedbackFull:
            let folder = ScenarioFiles.folder("Feedback")
            return FeedbackDraft(message: text.dinner, screenshots: ScenarioFiles.photos(3, in: folder).compactMap { try? Data(contentsOf: $0) })
        case .feedbackWaiting:
            // Rounded up to "5 hours", however long the launch takes.
            return FeedbackDraft(sendsAgainAt: .now.addingTimeInterval(4.5 * 3600))
        case .feedbackSent:
            return FeedbackDraft(message: text.dinner)
        default:
            return FeedbackDraft()
        }
    }

    func save(_ draft: FeedbackDraft) {}
}

final class ScenarioNetworkPathMonitor: NetworkPathMonitoring {
    var onChange: (() -> Void)?
    func start() {}
    func stop() {}
}

final class ScenarioHaptics: HapticsGate {
    func light() {}
    func heavy() {}
    func success() {}
    func warning() {}
}

/// A fixed answer, so StoreKit is never asked.
nonisolated struct ScenarioAdRemovalGate: AdRemovalGate {
    let adFree: Bool
    func isAdFree() async -> Bool { adFree }
    func displayPrice() async -> String? { "$1.99" }
    func purchase() async throws(AdRemovalError) -> Bool { false }
    func restore() async -> Bool { adFree }
    func entitlementUpdates() -> AsyncStream<Bool> { AsyncStream { $0.finish() } }
}

/// The same made-up ad every time, without the ad network.
final class ScenarioAdGate: AdGate {
    let consent: AdConsentStatus
    let allowsTrackingQuestion = true
    init(consent: AdConsentStatus = .notNeeded) { self.consent = consent }
    func refreshConsent() async {}
    func prepare() async -> Bool { true }
    func loadAd() async -> NativeAdContent? {
        let icon = UIGraphicsImageRenderer(size: CGSize(width: 102, height: 102)).pngData { context in
            UIColor.systemOrange.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 102, height: 102))
            ("🧭" as NSString).draw(at: CGPoint(x: 19, y: 13), withAttributes: [.font: UIFont.systemFont(ofSize: 60)])
        }
        return NativeAdContent(id: UUID(), headline: "Plan your next trip", callToAction: "Install", icon: icon)
    }
    func askForConsent() async {}
}
#endif
