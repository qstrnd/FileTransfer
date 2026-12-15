import SwiftUI

/// Banner slot: above the collapsed transfer curtain in portrait, under the
/// peers in landscape.
///
/// Placeholder only: no ad network is integrated, so the slot shows a neutral
/// "Ad" card. An ad SDK's banner view would replace `placeholder` and nothing
/// else. The trailing button buys the one-time "Remove Ads" purchase.
struct AdBannerView: View {
    @Bindable var viewModel: AdBannerViewModel

    var body: some View {
        Group {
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
        HStack(spacing: 10) {
            placeholder
            Spacer(minLength: 8)
            Button {
                Task { await viewModel.removeAds() }
            } label: {
                if viewModel.isPurchasing {
                    ProgressView().controlSize(.small)
                } else {
                    Text(viewModel.price.map { String(localized: "Remove Ads · \($0)") } ?? String(localized: "Remove Ads"))
                        .font(.footnote.weight(.semibold))
                }
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .disabled(viewModel.isPurchasing)
        }
        .padding(.horizontal, 12)
        .frame(height: 52)
        .background(Color(.secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(Color(.separator).opacity(0.4), lineWidth: 0.5))
    }

    private var placeholder: some View {
        HStack(spacing: 8) {
            Text("AD")
                .font(.caption2.weight(.bold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 4))
            Text("Your ad could be here")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Advertisement")
    }
}
