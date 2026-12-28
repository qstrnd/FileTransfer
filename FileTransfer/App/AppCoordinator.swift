import AdsFeature
import AppIntents
import CoreRating
import CoreSystem
import CoreSystemInterfaces
import DataExchange
import Domain
import FeedbackFeature
import Foundation
import HowItWorksFeature
import Observation
import ShareHandoff
import Storage
import SwiftData
import SwiftUI
import TransferFeature

@MainActor
@Observable
final class AppCoordinator {
    /// Lives on while the profile is edited, and its connections with it.
    private(set) var searchViewModel: SearchViewModel?
    private(set) var isEditingProfile = false
    /// The Search screen, unless the profile screen is in its place.
    var visibleSearch: SearchViewModel? { isEditingProfile ? nil : searchViewModel }
    /// The story shown once before the profile screen on first launch.
    private(set) var firstLaunchStory: HowItWorksViewModel?
    /// The same story, or only its permissions, over the Search screen,
    /// opened from the ⋯ menu.
    var replayedStory: HowItWorksViewModel?
    /// The "Send Feedback" form, opened from the ⋯ menu.
    var feedback: FeedbackViewModel?
    /// App-scoped: the ad-free entitlement outlives any one Search screen.
    /// Nil where there are no ads (Mac).
    let adBanner: AdBannerViewModel?
    /// Draws an ad with the network that delivered it.
    let adCard: (NativeAdContent) -> AnyView

    private var wasInBackground = false
    private let service: any NearbySessionService
    /// Nil hides browser access; scenario mode brings its own.
    private let browserAccess: (any BrowserAccessGate)?
    /// Nil where there are no ads (Mac).
    private let trackingGate: (any TrackingPermissionGate)?
    private let localNetworkGate: () -> any LocalNetworkAccessGate
    private let identityStore: any DeviceIdentityStore
    private let connectionHistory: any ConnectionHistoryStore
    private let profileStore: any UserProfileStore
    private let howItWorksStore: any HowItWorksStore
    private let feedbackGate: any FeedbackGate
    private let feedbackDraftStore: any FeedbackDraftStore
    /// Kept while it sends, so reopening the form shows how that goes.
    private var lastFeedback: FeedbackViewModel?
    /// A page shown inside the app.
    var webPage: WebPage?
    private let historyStore: TransferHistoryStore
    /// Nil counts nothing.
    private let usage: (any UsageGate)?
    /// Builds the Search screen's view model in place of the live wiring.
    /// Set only by scenario mode (Debug builds).
    private let searchViewModelFactory: SearchViewModelFactory?
    private let attachmentCache: any AttachmentCacheGate = TransferAttachmentCache()
    /// Items the share extension leaves in the App Group. Nil without the
    /// App Group entitlement.
    private let shareInbox: (any ShareHandoffInboxGate)? = AppGroupShareHandoffStore()

    /// The device name and emoji onboarding offers; nil reads the device's.
    /// Set by scenario mode, so screenshots don't show "Simulator".
    var onboardingDeviceInfo: (() -> DeviceInfo.Identity)?

    #if DEBUG
    /// Set when the app runs a scenario (snapshots, App Store screenshots).
    var scenarioWorld: ScenarioWorld?
    #endif

    /// The most recently saved profile, used to pre-fill the onboarding screen
    /// when the user navigates back from the search screen.
    var savedProfile: UserProfile? { profileStore.savedProfile }

    init(
        service: (any NearbySessionService)? = nil,
        identityStore: any DeviceIdentityStore = KeyDeviceIdentityStore(),
        connectionHistory: any ConnectionHistoryStore = UserDefaultsConnectionHistoryStore(),
        profileStore: any UserProfileStore = UserDefaultsUserProfileStore(),
        howItWorksStore: any HowItWorksStore = UserDefaultsHowItWorksStore(),
        historyStore: TransferHistoryStore? = nil,
        adBanner: AdBannerViewModel? = nil,
        trackingGate: (any TrackingPermissionGate)? = AppCoordinator.makeTrackingGate(),
        localNetworkGate: @escaping () -> any LocalNetworkAccessGate = { LocalNetworkAccessChecker(serviceType: HTTPFileTransferServer.bonjourServiceType) },
        feedbackGate: any FeedbackGate = FeedbackService(),
        feedbackDraftStore: any FeedbackDraftStore = FeedbackDraftService(),
        usage: (any UsageGate)? = nil,
        searchViewModelFactory: SearchViewModelFactory? = nil
    ) {
        self.usage = usage
        self.feedbackGate = feedbackGate
        self.feedbackDraftStore = feedbackDraftStore
        self.identityStore = identityStore
        self.connectionHistory = connectionHistory
        self.profileStore = profileStore
        self.howItWorksStore = howItWorksStore
        self.trackingGate = trackingGate
        self.localNetworkGate = localNetworkGate
        let history = historyStore ?? Self.makeHistoryStore()
        self.historyStore = history
        if let service {
            self.service = service
            browserAccess = nil
        } else {
            let server = BrowserAccessServer(history: { history.records }, thumbnails: HistoryThumbnailService())
            browserAccess = server
            self.service = BrowserAwareNearbyService(nearby: HybridNearbyService(
                direct: NetworkNearbyService(knownDevices: { connectionHistory.allRecords().filter { $0.keyFingerprint != nil }.map(\.deviceID) }),
                unfinishedSends: UnfinishedSendStore()), browser: server)
        }
        let live = Self.makeAds(usage: usage)
        self.adBanner = adBanner ?? live.banner
        adCard = adBanner == nil ? live.card : { AnyView(SampleAdCard(content: $0)) }
        self.searchViewModelFactory = searchViewModelFactory
        // All stored properties are initialised — safe to reference self.
        // Skip onboarding if the user has already set up their profile.
        if let profile = profileStore.savedProfile {
            searchViewModel = makeSearchViewModel(emoji: profile.emoji, name: profile.name)
        } else if !howItWorksStore.hasSeenStory {
            showFirstLaunchStory()
        }
        followAppState()
        followIntents()
    }

    /// What Shortcuts and Siri leave to send, and the screen they open.
    private func followIntents() {
        SendIntentInbox.onArrival = { [weak self] in self?.searchViewModel?.refreshSharedItems(from: .shortcut) }
        LaunchActionInbox.handler = { [weak self] in self?.start($0) }
        SystemDeviceList.update()
    }

    /// Leaving the app ends connections; covering a screen inside it doesn't.
    /// Followed here because a covered screen doesn't always hear about it.
    private func followAppState() {
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.wasInBackground = true
                self?.searchViewModel?.handleBackground()
                // Siri and the widget learn the names of new devices.
                SystemDeviceList.update()
            }
        }
        center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard self?.wasInBackground == true else { return }
                self?.wasInBackground = false
                self?.searchViewModel?.handleForeground()
            }
        }
    }

    private static func makeAds(usage: (any UsageGate)?) -> (banner: AdBannerViewModel?, card: (NativeAdContent) -> AnyView) {
        #if !targetEnvironment(macCatalyst)
        if let service = AdMobService() {
            return (
                AdBannerViewModel(gate: StoreKitAdRemovalService(), ads: service, usage: usage),
                { content in
                    guard let ad = service.nativeAd(for: content) else { return AnyView(EmptyView()) }
                    return AnyView(AdMobCard(content: content, ad: ad))
                }
            )
        }
        #endif
        return (nil, { _ in AnyView(EmptyView()) })
    }

    private static func makeHistoryStore() -> TransferHistoryStore {
        // Transfer history is device-local; CloudKit sync is explicitly disabled
        // so records never leave the device (the iCloud entitlement is removed too).
        do {
            let container = try ModelContainer(
                for: TransferItem.self,
                configurations: ModelConfiguration(cloudKitDatabase: .none)
            )
            return TransferHistoryStore(context: ModelContext(container))
        } catch {
            // Fallback to in-memory if the on-disk container fails to open.
            let container = try! ModelContainer(
                for: TransferItem.self,
                configurations: ModelConfiguration(isStoredInMemoryOnly: true)
            )
            return TransferHistoryStore(context: ModelContext(container))
        }
    }

    // MARK: - Navigation

    func proceedFromOnboarding(emoji: String, name: String) {
        profileStore.save(UserProfile(emoji: emoji, name: name))
        withAnimation(.spring(response: 0.55, dampingFraction: 0.85)) {
            if let searchViewModel {
                searchViewModel.changeProfile(emoji: emoji, name: name)
            } else {
                searchViewModel = makeSearchViewModel(emoji: emoji, name: name)
                usage?.count(.profileCreated)
            }
            isEditingProfile = false
        }
    }

    private func backToOnboarding() {
        withAnimation(.spring(response: 0.55, dampingFraction: 0.85)) {
            isEditingProfile = true
        }
    }

    // MARK: - How It Works

    /// - Parameter start: The first chapter shown; scenarios open on others.
    func showFirstLaunchStory(from start: HowItWorksPage = .story(.find), permissionsOnly: Bool = false) {
        firstLaunchStory = HowItWorksViewModel(
            permissionsOnly: permissionsOnly,
            start: start,
            permissions: makePermissions(wasNetworkAsked: false),
            usage: usage,
            onStoryTold: { [weak self] in self?.howItWorksStore.markStorySeen() },
            onFinish: { [weak self] in withAnimation(.smooth(duration: 0.4)) { self?.firstLaunchStory = nil } }
        )
    }

    func replayStory() {
        replayedStory = HowItWorksViewModel(
            isReplay: true,
            // The Search screen has been using the network all along.
            permissions: makePermissions(wasNetworkAsked: true),
            onFinish: { [weak self] in self?.replayedStory = nil }
        )
    }

    func showPermissions() {
        replayedStory = HowItWorksViewModel(
            isReplay: true,
            permissionsOnly: true,
            permissions: makePermissions(wasNetworkAsked: true),
            onFinish: { [weak self] in self?.replayedStory = nil }
        )
    }

    private func makePermissions(wasNetworkAsked: Bool) -> PermissionsViewModel {
        let permissions = PermissionsViewModel(
            networkGate: localNetworkGate(),
            trackingGate: trackingGate,
            consentGate: adBanner.map(AdBannerConsent.init),
            hasAds: { [adBanner] in adBanner?.offersRemoval ?? false },
            usage: usage,
            wasNetworkAsked: wasNetworkAsked
        )
        Task {
            // Finds out whether Remove Ads was bought. If it was, the ad
            // network isn't contacted.
            await adBanner?.start()
            await permissions.refreshConsent()
        }
        return permissions
    }

    // MARK: - Feedback

    func showFeedback() {
        if let lastFeedback, lastFeedback.state == .sending {
            feedback = lastFeedback
            return
        }
        #if targetEnvironment(macCatalyst)
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let system = "Mac, macOS \(version.majorVersion).\(version.minorVersion)"
        #else
        let device = UIDevice.current
        let system = "\(device.model), \(device.systemName) \(device.systemVersion)"
        #endif
        let form = FeedbackViewModel(
            gate: feedbackGate,
            store: feedbackDraftStore,
            screenshotGate: ScreenshotService(),
            appVersion: "\(Self.version) (\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"))",
            system: system
        )
        lastFeedback = form
        feedback = form
    }

    // MARK: - Web pages

    struct WebPage: Identifiable {
        let url: URL
        var id: URL { url }
    }

    func showPrivacyPolicy() { webPage = WebPage(url: AppWebsite.privacyPolicy.url()) }

    private static var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
    }

    private static func makeTrackingGate() -> (any TrackingPermissionGate)? {
        #if targetEnvironment(macCatalyst)
        nil
        #else
        TrackingPermissionService()
        #endif
    }

    // MARK: - Links

    /// The share extension opens the app with a share link after saving the
    /// items. Before onboarding is done there's no Search screen yet; it
    /// picks the items up when it starts.
    func handleOpenURL(_ url: URL) {
        if let request = LaunchRequest(url: url, key: WidgetDeviceStore()?.linkKey) { return start(request.action, deviceID: request.deviceID) }
        guard ShareHandoffLink.isShareLink(url) else { return }
        searchViewModel?.refreshSharedItems()
    }

    /// From a widget, a control or a shortcut.
    private func start(_ action: LaunchAction, deviceID: UUID? = nil) {
        // One forgotten since is chosen in the app again.
        let device = deviceID.flatMap { id in DeviceQuery.records().first { $0.wasCalled(id) } }
            .map { DeviceEntity(id: $0.deviceID, name: $0.displayName) }
        Task {
            do {
                switch action {
                case .clipboard: try await SendIntentInbox.leaveClipboard(for: device)
                case .latestPhoto: try await SendIntentInbox.leaveLatestPhoto(for: device)
                case .browser:
                    await AppActivity.untilActive()
                    searchViewModel?.browserAccess?.openSheet()
                }
            } catch {
                let reason = (error as? SendIntentError)?.localizedStringResource
                searchViewModel?.showNothingToSend(reason.map { String(localized: $0) } ?? error.localizedDescription)
            }
        }
    }

    // MARK: - Factory

    private func makeSearchViewModel(emoji: String, name: String) -> SearchViewModel {
        let onBack: () -> Void = { [weak self] in self?.backToOnboarding() }
        if let searchViewModelFactory {
            return searchViewModelFactory(emoji, name, onBack)
        }
        let identity = identityStore
        return SearchViewModel(
            emoji: emoji,
            name: name,
            deviceID: identity.deviceID,
            service: service,
            localNetworkAccessGate: localNetworkGate(),
            networkPathMonitor: SystemNetworkPathMonitor(),
            connectionHistory: connectionHistory,
            historyStore: historyStore,
            attachmentCache: attachmentCache,
            haptics: HapticFeedbackService.shared,
            shareInbox: shareInbox,
            browserAccessGate: browserAccess,
            linkHandler: SystemLinkHandler(),
            isScreenClear: { [weak self] in self?.visibleSearch != nil && OpenScreens.areNone },
            rating: AskForRatingUseCase(
                store: UserDefaultsRatingHistoryStore(), prompt: AppStoreRatingPrompt(), version: Self.version
            ),
            usage: usage,
            onBack: onBack
        )
    }
}

typealias SearchViewModelFactory = @MainActor (_ emoji: String, _ name: String, _ onBack: @escaping () -> Void) -> SearchViewModel
