// Google's SDK has no Mac version, so the Mac app has no ads.
#if !targetEnvironment(macCatalyst)
import AppTrackingTransparency
import GoogleMobileAds
import OSLog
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

    private let adUnitID: String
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
        await updateConsent()
        // An earlier answer still counts when the update failed (offline).
        guard ConsentInformation.shared.canRequestAds else { return false }
        await requestTrackingIfNeeded()
        if !isStarted {
            isStarted = true
            let configuration = MobileAds.shared.requestConfiguration
            configuration.setPublisherFirstPartyIDEnabled(isTrackingAllowed)
            configuration.coarseLocationCollectionEnabled = false
            configuration.maxAdContentRating = .general
            await MobileAds.shared.start()
        }
        return true
    }

    private func updateConsent() async {
        let failure: (any Error)? = await withCheckedContinuation { continuation in
            ConsentInformation.shared.requestConsentInfoUpdate(with: RequestParameters()) { continuation.resume(returning: $0) }
        }
        if let failure {
            Self.log.error("Consent update failed: \(failure.localizedDescription, privacy: .public)")
            return
        }
        let formFailure: (any Error)? = await withCheckedContinuation { continuation in
            ConsentForm.loadAndPresentIfRequired(from: nil) { continuation.resume(returning: $0) }
        }
        if let formFailure {
            Self.log.error("Consent form failed: \(formFailure.localizedDescription, privacy: .public)")
        }
    }

    private var isTrackingAllowed: Bool {
        ATTrackingManager.trackingAuthorizationStatus == .authorized
    }

    /// iOS shows the prompt once and remembers the answer.
    private func requestTrackingIfNeeded() async {
        let consent = UserDefaults.standard
        guard ATTrackingManager.trackingAuthorizationStatus == .notDetermined,
              AdTrackingPolicy.asksForTracking(
                  gdprApplies: consent.object(forKey: "IABTCF_gdprApplies") as? Int,
                  purposeConsents: consent.string(forKey: "IABTCF_PurposeConsents")
              ) else { return }
        // Behind another prompt (local network, on the first launch) iOS
        // would drop this one without showing it.
        while UIApplication.shared.applicationState != .active {
            guard (try? await Task.sleep(for: .milliseconds(300))) != nil else { return }
        }
        _ = await ATTrackingManager.requestTrackingAuthorization()
    }

    var offersPrivacyChoices: Bool {
        ConsentInformation.shared.privacyOptionsRequirementStatus == .required
    }

    func showPrivacyChoices() async {
        let failure: (any Error)? = await withCheckedContinuation { continuation in
            ConsentForm.presentPrivacyOptionsForm(from: nil) { continuation.resume(returning: $0) }
        }
        if let failure {
            Self.log.error("Privacy choices failed: \(failure.localizedDescription, privacy: .public)")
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
