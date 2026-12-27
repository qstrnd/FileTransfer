@testable import AdsFeature
@testable import Domain
@testable import FileTransfer
import Foundation
import Testing
@testable import TransferFeature

private final class MockAdRemovalGate: AdRemovalGate, @unchecked Sendable {
    var adFree = false
    var purchaseResult: Result<Bool, AdRemovalError> = .success(true)
    var restoreResult = false
    let stream: AsyncStream<Bool>
    let continuation: AsyncStream<Bool>.Continuation

    init() { (stream, continuation) = AsyncStream.makeStream(of: Bool.self) }

    func isAdFree() async -> Bool { adFree }
    func displayPrice() async -> String? { "$1.99" }
    func purchase() async throws(AdRemovalError) -> Bool { try purchaseResult.get() }
    func restore() async -> Bool { restoreResult }
    func entitlementUpdates() -> AsyncStream<Bool> { stream }
}

private final class MockAdGate: AdGate {
    var canRequest = true
    var hasAd = true
    var consent = AdConsentStatus.notNeeded
    var allowsTrackingQuestion = true
    private(set) var consentRequests = 0
    /// Runs while an ad is loading.
    var whileLoading: () async -> Void = {}
    private(set) var prepareCount = 0
    private(set) var loadCount = 0

    func prepare() async -> Bool { prepareCount += 1; return canRequest }
    func loadAd() async -> NativeAdContent? {
        loadCount += 1
        await whileLoading()
        return hasAd ? NativeAdContent(id: UUID(), headline: "Ad \(loadCount)", callToAction: nil, icon: nil) : nil
    }
    func refreshConsent() async { consentRequests += 1 }
    func askForConsent() async { consentRequests += 1 }
}

private final class TestClock { var now = Date(timeIntervalSince1970: 1_000_000) }

@MainActor
struct AdBannerViewModelTests {
    private let ads = MockAdGate()
    private let clock = TestClock()
    private let usage = CountingUsageGate()

    @Test func countsTheOfferAndThePurchase() async {
        let gate = MockAdRemovalGate()
        let vm = makeViewModel(gate)
        vm.asksToRemove = true
        gate.purchaseResult = .success(false)
        await vm.removeAds()
        #expect(usage.events == [.removeAdsOpened], "cancelled in the App Store's sheet")
        gate.purchaseResult = .success(true)
        await vm.removeAds()
        #expect(usage.events == [.removeAdsOpened, .removeAdsBought])
    }

    private func makeViewModel(_ gate: MockAdRemovalGate = MockAdRemovalGate()) -> AdBannerViewModel {
        AdBannerViewModel(gate: gate, ads: ads, usage: usage, now: { [clock] in clock.now })
    }

    @Test func peopleWhoPaidNeverReachTheAdNetwork() async {
        let gate = MockAdRemovalGate(); gate.adFree = true
        let vm = makeViewModel(gate)
        await vm.start()
        await vm.refreshAd()
        #expect(ads.prepareCount == 0 && ads.loadCount == 0)
        #expect(vm.offersRemoval == false)
    }

    @Test func noAdMeansNoBannerButThePurchaseStaysOnOffer() async {
        ads.hasAd = false
        let vm = makeViewModel()
        await vm.start()
        await vm.refreshAd()
        #expect(vm.showsBanner == false)
        #expect(vm.offersRemoval)
    }

    @Test func withoutConsentNoAdIsRequested() async {
        ads.canRequest = false
        let vm = makeViewModel()
        await vm.start()
        await vm.refreshAd()
        #expect(ads.loadCount == 0)
        #expect(vm.showsBanner == false)
    }

    @Test func consentIsAskedOnceAndAdsAreReplacedWhenDue() async {
        let vm = makeViewModel()
        await vm.start()
        await vm.refreshAd()
        let first = vm.ad
        clock.now += 60
        await vm.refreshAd()
        #expect(vm.ad == first)
        clock.now += AdRefreshPolicy.adLifetime
        await vm.refreshAd()
        #expect(vm.ad != first && vm.ad != nil)
        #expect(ads.prepareCount == 1 && ads.loadCount == 2)
    }

    @Test func buyingWhileAnAdLoadsKeepsTheBannerAway() async {
        let vm = makeViewModel()
        await vm.start()
        ads.whileLoading = { await vm.removeAds() }
        await vm.refreshAd()
        #expect(ads.loadCount == 1)
        #expect(vm.ad == nil && vm.showsBanner == false)
    }

    @Test func changingPrivacyChoicesAsksForConsentAgain() async {
        ads.consent = .canChange
        let vm = makeViewModel()
        await vm.start()
        await vm.refreshAd()
        #expect(vm.consent == .canChange)
        ads.canRequest = false
        await vm.askForConsent()
        #expect(ads.prepareCount == 2)
        #expect(vm.showsBanner == false)
    }

    @Test func peopleWhoPaidAreNeverAskedForConsent() async {
        let gate = MockAdRemovalGate(); gate.adFree = true
        ads.consent = .notAsked
        let vm = makeViewModel(gate)
        await vm.start()
        await vm.refreshConsent()
        await vm.askForConsent()
        #expect(vm.consent == .notNeeded)
        #expect(ads.consentRequests == 0)
    }

    /// On first launch the permissions come before the Search screen.
    @Test func answeringBeforeTheFirstAdLoadsNone() async {
        ads.consent = .notAsked
        let vm = makeViewModel()
        await vm.start()
        await vm.askForConsent()
        #expect(ads.consentRequests == 1 && ads.prepareCount == 0)
    }

    @Test func showsBannerWithPriceWhenNotPurchased() async {
        let vm = makeViewModel()
        #expect(vm.showsBanner == false)   // hidden until checked: no flash for paying users
        await vm.start()
        await vm.refreshAd()
        #expect(vm.showsBanner)
        #expect(vm.price == "$1.99")
    }

    @Test func staysHiddenWhenAlreadyAdFree() async {
        let gate = MockAdRemovalGate(); gate.adFree = true
        let vm = makeViewModel(gate)
        await vm.start()
        await vm.refreshAd()
        #expect(vm.showsBanner == false)
    }

    @Test func successfulPurchaseHidesBanner() async {
        let vm = makeViewModel()
        await vm.start()
        await vm.refreshAd()
        await vm.removeAds()
        #expect(vm.showsBanner == false)
        #expect(vm.isPurchasing == false)
    }

    @Test func cancelledPurchaseKeepsBannerWithoutError() async {
        let gate = MockAdRemovalGate(); gate.purchaseResult = .success(false)
        let vm = makeViewModel(gate)
        await vm.start()
        await vm.refreshAd()
        await vm.removeAds()
        #expect(vm.showsBanner)
        #expect(vm.errorMessage == nil)
    }

    @Test func failedPurchaseShowsError() async {
        let gate = MockAdRemovalGate(); gate.purchaseResult = .failure(.productUnavailable)
        let vm = makeViewModel(gate)
        await vm.start()
        await vm.refreshAd()
        await vm.removeAds()
        #expect(vm.showsBanner)
        #expect(vm.errorMessage == AdBannerViewModel.message(for: .productUnavailable))
    }

    @Test func restoreWithoutPurchaseExplains() async {
        let vm = makeViewModel()
        await vm.start()
        await vm.refreshAd()
        await vm.restore()
        #expect(vm.showsBanner)
        #expect(vm.errorMessage != nil)
    }

    @Test func externalEntitlementChangeHidesBanner() async throws {
        let gate = MockAdRemovalGate()
        let vm = makeViewModel(gate)
        await vm.start()
        await vm.refreshAd()
        gate.continuation.yield(true)
        for _ in 0..<50 where vm.showsBanner { try await Task.sleep(for: .milliseconds(10)) }
        #expect(vm.showsBanner == false)
    }
}
