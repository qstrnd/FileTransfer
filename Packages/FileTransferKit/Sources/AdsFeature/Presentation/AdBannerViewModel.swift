import Domain
import Foundation
import Observation

/// State for the banner slot above the transfer curtain and its one-time
/// "Remove Ads" purchase. Hidden until the entitlement has been checked and an
/// ad has loaded; the ad network is never contacted for people who paid.
@Observable
public final class AdBannerViewModel {
    /// The ad to show, once one has loaded.
    public private(set) var ad: NativeAdContent?
    /// Whether "Remove Ads" is worth offering. Doesn't depend on an ad being
    /// there, so the purchase can always be found.
    public private(set) var offersRemoval = false
    private(set) var price: String?
    private(set) var isPurchasing = false
    /// The question with the price, asked by the ✕ beside the ad and by the ⋯ menu.
    public var asksToRemove = false {
        didSet { if asksToRemove, !oldValue { usage?.count(.removeAdsOpened) } }
    }
    var errorMessage: String?

    private let gate: any AdRemovalGate
    private let ads: any AdGate
    private let usage: (any UsageGate)?
    private let now: () -> Date
    private var updatesTask: Task<Void, Never>?
    private var isPrepared = false
    private var isRefreshing = false
    private var lastAttempt: Date?

    public init(gate: any AdRemovalGate, ads: any AdGate, usage: (any UsageGate)? = nil, now: @escaping () -> Date = { .now }) {
        self.gate = gate
        self.ads = ads
        self.usage = usage
        self.now = now
    }

    public var showsBanner: Bool { offersRemoval && ad != nil }

    var removeAdsTitle: String {
        price.map { String(localized: "Remove Ads · \($0)") } ?? String(localized: "Remove Ads")
    }

    public func start() async {
        guard updatesTask == nil else { return }
        let updates = gate.entitlementUpdates()
        updatesTask = Task { [weak self] in
            for await adFree in updates { self?.setAdFree(adFree) }
        }
        setAdFree(await gate.isAdFree())
        if offersRemoval { price = await gate.displayPrice() }
    }

    /// Loads an ad when one is due. Called regularly while the app is in front.
    func refreshAd() async {
        guard offersRemoval, !isRefreshing,
              AdRefreshPolicy.needsAd(hasAd: ad != nil, lastAttempt: lastAttempt, now: now()) else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        lastAttempt = now()
        if !isPrepared {
            isPrepared = await ads.prepare()
        }
        guard isPrepared, let loaded = await ads.loadAd() else {
            // The one on screen has run its time.
            ad = nil
            return
        }
        // Bought while it was loading.
        ad = offersRemoval ? loaded : nil
    }

    // MARK: Consent

    public var consent: AdConsentStatus { offersRemoval ? ads.consent : .notNeeded }
    public var allowsTrackingQuestion: Bool { ads.allowsTrackingQuestion }

    public func refreshConsent() async {
        guard offersRemoval else { return }
        await ads.refreshConsent()
    }

    public func askForConsent() async {
        guard offersRemoval else { return }
        await ads.askForConsent()
        // On first launch the Search screen loads the first ad.
        guard lastAttempt != nil else { return }
        // The answer may allow ads that weren't allowed before, or the reverse.
        isPrepared = false
        lastAttempt = nil
        ad = nil
        await refreshAd()
    }

    private func setAdFree(_ adFree: Bool) {
        offersRemoval = !adFree
        guard adFree else { return }
        ad = nil
    }

    func removeAds() async {
        guard !isPurchasing else { return }
        isPurchasing = true
        defer { isPurchasing = false }
        do {
            if try await gate.purchase() {
                setAdFree(true)
                usage?.count(.removeAdsBought)
            }
        } catch {
            errorMessage = Self.message(for: error)
        }
    }

    public func restore() async {
        if await gate.restore() {
            setAdFree(true)
        } else {
            errorMessage = String(localized: "No previous purchase was found for this Apple Account.")
        }
    }

    public nonisolated static func message(for error: AdRemovalError) -> String {
        switch error {
        case .productUnavailable: String(localized: "The App Store isn't reachable right now. Try again later.")
        case .purchaseFailed:     String(localized: "The purchase didn't go through. You haven't been charged.")
        case .verificationFailed: String(localized: "The App Store couldn't verify the purchase.")
        }
    }
}
