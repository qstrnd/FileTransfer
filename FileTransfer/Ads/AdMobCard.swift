#if !targetEnvironment(macCatalyst)
import AdsFeature
import GoogleMobileAds
import SwiftUI
import TransferFeature

/// Draws an AdMob native ad. The one view that imports the ad SDK: AdMob only
/// counts an ad shown inside its own `NativeAdView`.
struct AdMobCard: UIViewRepresentable {
    let content: NativeAdContent
    let ad: NativeAd

    func makeUIView(context: Context) -> AdMobCardView { AdMobCardView() }

    func updateUIView(_ view: AdMobCardView, context: Context) {
        view.show(content, ad: ad)
    }
}

final class AdMobCardView: NativeAdView {
    private let choices = AdChoicesView()
    private lazy var layout = AdCardLayout(in: self, choices: choices)
    private var content: NativeAdContent?
    private var lastWidth: CGFloat = 0

    func show(_ content: NativeAdContent, ad: NativeAd) {
        guard self.content != content else { return }
        self.content = content
        layout.show(content, width: bounds.width)
        headlineView = layout.headline
        iconView = layout.icon
        callToActionView = layout.callToAction
        // AdMob fills these in when the ad is set, so the ad comes last.
        adChoicesView = choices
        nativeAd = ad
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width != lastWidth, let content else { return }
        lastWidth = bounds.width
        layout.show(content, width: lastWidth)
    }
}
#endif
