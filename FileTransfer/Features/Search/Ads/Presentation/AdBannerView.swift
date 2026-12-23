import SwiftUI

/// Banner slot: above the collapsed transfer curtain in portrait, under the
/// peers in landscape.
///
/// Placeholder only: no ad network is integrated, so the slot shows a neutral
/// "Ad" card. An ad SDK's banner view would replace `placeholder` and nothing
/// else. The trailing button buys the one-time "Remove Ads" purchase.
struct AdBannerView: View {
    static let height: CGFloat = 52

    @Bindable var viewModel: AdBannerViewModel

    var body: some View {
        // Not a Group: an empty one has no view to run the task on, and the
        // banner only shows once the task has run.
        ZStack {
            if viewModel.showsBanner {
                banner.transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(.easeInOut(duration: 0.25), value: viewModel.showsBanner)
        .task { await viewModel.start() }
        .alert("Remove Ads",
               isPresented: Binding(get: { viewModel.errorMessage != nil },
                                    set: { if !$0 { viewModel.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
    }

    private var banner: some View {
        HStack(spacing: 0) {
            placeholder
            Spacer(minLength: 10)
            Button {
                Task { await viewModel.removeAds() }
            } label: {
                if viewModel.isPurchasing {
                    ProgressView().controlSize(.small)
                } else {
                    Text(viewModel.price.map { String(localized: "Remove Ads · \($0)") } ?? String(localized: "Remove Ads"))
                        .font(.footnote.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .disabled(viewModel.isPurchasing)
            // Takes the room it needs before the placeholder text does.
            .layoutPriority(1)
        }
        .padding(.leading, 18)
        .padding(.trailing, 12)
        .frame(height: Self.height)
        .glassEffect(in: Capsule())
    }

    private var placeholder: some View {
        HStack(spacing: 0) {
            Text("AD")
                .font(.caption2.weight(.bold))
                .fixedSize()
                .foregroundStyle(.secondary)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 4))
            // Left out where the button needs the room (small iPhones in
            // landscape).
            ViewThatFits(in: .horizontal) {
                Text("Your ad could be here")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.leading, 8)
                Color.clear.frame(width: 0, height: 0)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Advertisement")
    }
}
