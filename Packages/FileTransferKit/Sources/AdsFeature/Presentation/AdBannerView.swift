import SwiftUI

/// Banner slot: above the collapsed transfer curtain in portrait, at the bottom
/// of the open one, and under the peers in landscape. Empty until there's an ad, so it takes no room offline.
///
/// The button that buys "Remove Ads" is a separate shape beside the ad: Google
/// doesn't allow controls that invite accidental taps on it.
public struct AdBannerView: View {
    public static let height: CGFloat = 52

    @Bindable public var viewModel: AdBannerViewModel
    /// Draws the ad itself; the ad network needs a view of its own.
    public var card: (NativeAdContent) -> AnyView = { AnyView(SampleAdCard(content: $0)) }

    public init(viewModel: AdBannerViewModel, card: @escaping (NativeAdContent) -> AnyView = { AnyView(SampleAdCard(content: $0)) }) {
        self.viewModel = viewModel
        self.card = card
    }

    public var body: some View {
        // Not a Group: an empty one has no view to run the task on, and the
        // banner only shows once the task has run.
        ZStack {
            if let ad = viewModel.ad, viewModel.showsBanner {
                banner(ad).transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(.easeInOut(duration: 0.25), value: viewModel.showsBanner)
        .task {
            await viewModel.start()
            while !Task.isCancelled {
                // Asked of the app: in portrait this view is hosted by the
                // UIKit curtain, which doesn't pass the scene phase on.
                if UIApplication.shared.applicationState == .active { await viewModel.refreshAd() }
                try? await Task.sleep(for: AdRefreshPolicy.checkInterval)
            }
        }
        // At launch the app often isn't active yet when the task starts, and
        // after a while in the background the ad may be too old to show.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            Task { await viewModel.refreshAd() }
        }
        .alert("Remove Ads",
               isPresented: Binding(get: { viewModel.errorMessage != nil },
                                    set: { if !$0 { viewModel.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
        // Here and not on the ✕: the menu asks too, also without an ad.
        .alert("Remove Ads", isPresented: $viewModel.asksToRemove) {
            Button(viewModel.removeAdsTitle) { Task { await viewModel.removeAds() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Pay once to hide ads on all your devices.")
        }
    }

    private func banner(_ ad: NativeAdContent) -> some View {
        HStack(spacing: 8) {
            card(ad)
                .frame(height: Self.height)
                // Behind the ad, not around it: glass turns the text of UIKit
                // labels with a background into solid blocks.
                .background { Color.clear
                        // Tinted, so a device scrolled behind the ad doesn't
                        // show through its text.
                        .glassEffect(.regular.tint(Color(.systemBackground).opacity(0.85)), in: Capsule())
                        // The open history has the same color as the ad.
                        .overlay { Capsule().strokeBorder(Color(.separator), lineWidth: 0.5) }
                 }
            removeButton
        }
    }

    private var removeButton: some View {
        Button {
            viewModel.asksToRemove = true
        } label: {
            ZStack {
                if viewModel.isPurchasing {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 44, height: 44)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: Circle())
        .disabled(viewModel.isPurchasing)
        .accessibilityLabel("Remove Ads")
    }
}
