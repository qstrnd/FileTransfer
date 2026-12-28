import CoreSystemInterfaces
import SwiftUI
import UIKit

/// One card for each system question: what it's for and what was answered.
///
/// The cards have no "Allow" button of their own. Apple's rules: a screen
/// before a system question leads to it with a neutral "Continue" and offers
/// no way around it.
struct PermissionCards: View {
    var viewModel: PermissionsViewModel
    /// An iPad, a Mac or an open Duo: there's room for larger cards.
    let isLarge: Bool

    var body: some View {
        ViewThatFits(in: .vertical) {
            VStack(spacing: 14) { cards; usageSwitch }
            // The switch stays in view: below the edge nobody would know of it.
            VStack(spacing: 14) {
                ScrollView { cards }.scrollBounceBehavior(.basedOnSize)
                usageSwitch
            }
        }
        .dynamicTypeSize((isLarge ? .xxLarge : .xSmall)...)
        .frame(maxWidth: isLarge ? 560 : 460)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// At most three, each in a place of its own and not in a `ForEach`: inside
    /// `ViewThatFits`, iOS 26.0 makes the rows of one on another thread, and
    /// the app ends.
    private var cards: some View {
        VStack(spacing: 14) {
            card(at: 0)
            card(at: 1)
            card(at: 2)
        }
        // Room for the next card's outline inside the scroll view.
        .padding(2)
    }

    @ViewBuilder
    private var usageSwitch: some View {
        if let sharesUsage = Binding(Bindable(viewModel).sharesUsage) {
            UsageSwitch(isOn: sharesUsage).padding(.horizontal, 2)
        }
    }

    @ViewBuilder
    private func card(at index: Int) -> some View {
        if viewModel.permissions.indices.contains(index) {
            let permission = viewModel.permissions[index]
            PermissionCard(
                permission: permission,
                introducesAds: permission == viewModel.firstAboutAds,
                answer: viewModel.answer(permission),
                isNext: !viewModel.isAsking && viewModel.next == permission,
                onChange: { Task { await viewModel.askForConsent() } }
            )
            .id(permission)
        }
    }
}

/// Not a system question like the cards, so it looks lighter and has no icon.
private struct UsageSwitch: View {
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Anonymous Usage Data").font(.subheadline.weight(.semibold))
                Text("Helps improve the app. Never used for ads.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 24))
    }
}

private struct PermissionCard: View {
    let permission: PermissionsViewModel.Permission
    let introducesAds: Bool
    let answer: PermissionAnswer
    let isNext: Bool
    let onChange: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: permission.symbol)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(permission.tint.gradient, in: .rect(cornerRadius: 12))
                .dynamicTypeSize(.large)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(permission.title).font(.headline)
                Text(permission.reason(introducesAds: introducesAds))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                ViewThatFits(in: .horizontal) {
                    HStack { status; if answer != .canChange { Spacer(minLength: 12) }; button }
                    VStack(alignment: .leading, spacing: 8) { status; button }
                }
                .font(.subheadline.weight(.semibold))
                .padding(.top, 6)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 24))
        .overlay {
            RoundedRectangle(cornerRadius: 24)
                .strokeBorder(Color.accentColor, lineWidth: 2)
                .opacity(isNext ? 1 : 0)
        }
        .animation(.smooth(duration: 0.3), value: answer)
        .animation(.smooth(duration: 0.3), value: isNext)
        .accessibilityElement(children: .contain)
    }

    private var status: some View {
        HStack(spacing: 6) {
            switch answer {
            case .notAsked:
                Image(systemName: "circle.dashed").accessibilityHidden(true)
                Text("Not asked yet")
            case .asking:
                ProgressView().controlSize(.small)
                Text("Checking…")
            case .on:
                Image(systemName: "checkmark.circle.fill").accessibilityHidden(true)
                Text("On")
            case .off:
                Image(systemName: "minus.circle.fill").accessibilityHidden(true)
                Text("Off")
            case .canChange:
                EmptyView()
            }
        }
        .lineLimit(1)
        .foregroundStyle(answer == .on ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
        .frame(minHeight: 24)
    }

    @ViewBuilder
    private var button: some View {
        if answer == .canChange {
            Button(action: onChange) { Text("Change Choices").lineLimit(1).minimumScaleFactor(0.8) }
                .buttonStyle(.borderless)
                .frame(minHeight: 24)
        } else if answer == .off {
            Button {
                guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                UIApplication.shared.open(url)
            } label: {
                Text("Open Settings").lineLimit(1).minimumScaleFactor(0.8)
            }
            .buttonStyle(.borderless)
        }
    }
}

private extension PermissionsViewModel.Permission {
    var symbol: String {
        switch self {
        case .localNetwork: "wifi"
        case .adConsent: "hand.raised.fill"
        case .tracking: "megaphone.fill"
        }
    }

    var tint: Color {
        switch self {
        case .localNetwork: .blue
        case .adConsent: .indigo
        case .tracking: .orange
        }
    }

    var title: LocalizedStringResource {
        switch self {
        case .localNetwork: "Local Network"
        case .adConsent: "Ad Privacy Choices"
        case .tracking: "Ad Tracking"
        }
    }

    /// The first card about ads says that there is one.
    func reason(introducesAds: Bool) -> LocalizedStringResource {
        switch self {
        case .localNetwork: "Needed to find devices nearby and send files to them."
        case .adConsent:
            introducesAds
                ? "The app shows a small ad from Google. Choose how Google may use data from this device."
                : "Google provides the ads. Choose how it may use data from this device."
        case .tracking: "The app shows a small ad. Tracking lets ads fit you better. What you send is never shared with advertisers."
        }
    }
}
