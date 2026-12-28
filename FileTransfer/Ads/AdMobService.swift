// Google's SDK has no Mac version, so the Mac app has no ads.
#if !targetEnvironment(macCatalyst)
import AdsFeature
import AppTrackingTransparency
import Domain
import GoogleMobileAds
import OSLog
import StoreKit
import UIKit
import UserMessagingPlatform

/// `AdGate` over Google AdMob, with consent through Google's User Messaging
/// Platform.
///
/// Ads are personalized only for people who allow tracking in the system's
/// prompt; iOS then gives the SDK the advertising identifier. Everyone else
/// gets non-personalized ads.
final class AdMobService: NSObject, AdGate {
    private static let log = Logger(subsystem: "com.qstrnd.FileTransfer", category: "Ads")

    /// Google's own test unit. Its ads count for nothing, so testers may tap
    /// them: taps on the live ones could get the AdMob account closed.
    private static let testAdUnitID = "ca-app-pub-3940256099942544/3986624511"

    private var adUnitID: String
    private var isStarted = false
    private var loader: AdLoader?
    private var loading: CheckedContinuation<NativeAdContent?, Never>?
    private var current: (id: UUID, ad: NativeAd)?

    init(adUnitID: String) {
        self.adUnitID = adUnitID
    }

    /// Nil without an ad unit in the Info.plist (`ADMOB_NATIVE_UNIT_ID` in the
    /// build settings).
    convenience init?(bundle: Bundle = .main) {
        guard let id = bundle.object(forInfoDictionaryKey: "AdMobNativeUnitID") as? String, !id.isEmpty else { return nil }
        self.init(adUnitID: id)
    }

    /// The network's object behind `content`, which its view needs to count
    /// the impression and the tap.
    func nativeAd(for content: NativeAdContent) -> NativeAd? {
        current?.id == content.id ? current?.ad : nil
    }

    // MARK: - Consent

    func prepare() async -> Bool {
        await refreshConsent()
        // Usually answered on the permissions screen by now.
        if consent != .canChange { await askForConsent() }
        // An earlier answer still counts when the update failed (offline).
        guard ConsentInformation.shared.canRequestAds else { return false }
        await requestTrackingIfNeeded()
        if !isStarted {
            isStarted = true
            if await Self.isTestVersion() { adUnitID = Self.testAdUnitID }
            let configuration = MobileAds.shared.requestConfiguration
            configuration.setPublisherFirstPartyIDEnabled(isTrackingAllowed)
            configuration.coarseLocationCollectionEnabled = false
            configuration.maxAdContentRating = .general
            await MobileAds.shared.start()
        }
        return true
    }

    /// Google tells by the user's location, and only for the messages published
    /// in AdMob (Europe, some US states). Its rules: ask on every launch, and
    /// don't work it out in any other way.
    func refreshConsent() async {
        let failure: (any Error)? = await withCheckedContinuation { continuation in
            ConsentInformation.shared.requestConsentInfoUpdate(with: RequestParameters()) { continuation.resume(returning: $0) }
        }
        if let failure {
            Self.log.error("Consent update failed: \(failure.localizedDescription, privacy: .public)")
        }
    }

    var consent: AdConsentStatus {
        let information = ConsentInformation.shared
        if information.consentStatus == .required { return .notAsked }
        return information.privacyOptionsRequirementStatus == .required ? .canChange : .notNeeded
    }

    func askForConsent() async {
        let changes = consent == .canChange
        let failure: (any Error)? = await withCheckedContinuation { continuation in
            if changes {
                ConsentForm.presentPrivacyOptionsForm(from: nil) { continuation.resume(returning: $0) }
            } else {
                ConsentForm.loadAndPresentIfRequired(from: nil) { continuation.resume(returning: $0) }
            }
        }
        if let failure {
            Self.log.error("Consent form failed: \(failure.localizedDescription, privacy: .public)")
        }
    }

    var allowsTrackingQuestion: Bool {
        let consent = UserDefaults.standard
        return AdTrackingPolicy.asksForTracking(
            gdprApplies: consent.object(forKey: "IABTCF_gdprApplies") as? Int,
            purposeConsents: consent.string(forKey: "IABTCF_PurposeConsents")
        )
    }

    private var isTrackingAllowed: Bool {
        ATTrackingManager.trackingAuthorizationStatus == .authorized
    }

    /// iOS shows the prompt once and remembers the answer.
    private func requestTrackingIfNeeded() async {
        guard ATTrackingManager.trackingAuthorizationStatus == .notDetermined, allowsTrackingQuestion else { return }
        // Behind another prompt (local network, on the first launch) iOS
        // would drop this one without showing it.
        while UIApplication.shared.applicationState != .active {
            guard (try? await Task.sleep(for: .milliseconds(300))) != nil else { return }
        }
        _ = await ATTrackingManager.requestTrackingAuthorization()
    }

    /// True in TestFlight, whose builds are the same as the App Store's; only
    /// the app's receipt tells them apart. Apple's reviewers get a test receipt
    /// too. Unknown counts as the App Store.
    private static func isTestVersion() async -> Bool {
        switch try? await AppTransaction.shared {
        case .verified(let app), .unverified(let app, _): app.environment != .production
        case nil: false
        }
    }

    // MARK: - Loading

    func loadAd() async -> NativeAdContent? {
        guard isStarted, loading == nil else { return nil }
        return await withCheckedContinuation { continuation in
            loading = continuation
            let request = Request()
            if !isTrackingAllowed {
                let extras = Extras()
                extras.additionalParameters = ["npa": "1"]
                request.register(extras)
            }
            let loader = AdLoader(adUnitID: adUnitID, rootViewController: nil, adTypes: [.native], options: nil)
            loader.delegate = self
            self.loader = loader
            loader.load(request)
        }
    }

    private func finish(_ content: NativeAdContent?) {
        loading?.resume(returning: content)
        loading = nil
        loader = nil
    }
}

extension AdMobService: NativeAdLoaderDelegate {
    func adLoader(_ adLoader: AdLoader, didReceive nativeAd: NativeAd) {
        guard let headline = nativeAd.headline else { return finish(nil) }
        let id = UUID()
        current = (id, nativeAd)
        finish(NativeAdContent(
            id: id,
            headline: headline,
            callToAction: nativeAd.callToAction,
            icon: nativeAd.icon?.image?.pngData()
        ))
    }

    func adLoader(_ adLoader: AdLoader, didFailToReceiveAdWithError error: any Error) {
        Self.log.info("No ad: \(error.localizedDescription, privacy: .public)")
        finish(nil)
    }
}
#endif
