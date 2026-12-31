import Domain
import SwiftUI

/// The ⋯ overflow button at the top of SearchView, grouped by what the rows are
/// for: sending again, the profile, behaviour settings, purchases, and contact.
///
/// The toggle-able settings live in `SettingsMenuViewModel`; the profile
/// shortcut is a plain navigation callback owned by the screen.
struct SettingsMenu: View {
    @Bindable var viewModel: SettingsMenuViewModel
    var onEditProfile: () -> Void
    var onShowHowItWorks: () -> Void
    var onShowPermissions: () -> Void
    var onShowDevices: () -> Void
    var onShowPrivacyPolicy: () -> Void = {}
    var onSendFeedback: () -> Void = {}
    /// Display name ("🦊 Clever Fox") of the device something was last sent
    /// to. Shows "Send to <name>" at the top when set.
    var lastRecipientName: String? = nil
    var onQuickResend: () -> Void = {}
    /// Shown as "Remove Ads" when set. Here too because the banner that offers
    /// it is empty when there's no ad.
    var onRemoveAds: (() -> Void)? = nil
    /// Shown as "Restore Purchases" when set.
    var onRestorePurchases: (() -> Void)? = nil
    /// Inset from the top-trailing corner it is placed in. Off when the
    /// caller positions the button itself (a side column).
    var insetFromCorner = true

    var body: some View {
        Menu {
            if let lastRecipientName {
                Section {
                    Button(
                        String(localized: "Send to \(lastRecipientName)", comment: "Sends to the device something was last sent to; followed by its emoji and name"),
                        systemImage: "arrow.uturn.forward"
                    ) { onQuickResend() }
                }
            }
            Section {
                Button("Edit Profile", systemImage: "person.crop.circle") { onEditProfile() }
                Button("How It Works", systemImage: "questionmark.circle") { onShowHowItWorks() }
                Button("Permissions", systemImage: "hand.raised") { onShowPermissions() }
            }
            Section {
                Button("Known Devices", systemImage: "laptopcomputer.and.iphone") { onShowDevices() }
                choiceMenu("Auto-connect", systemImage: "link",
                           current: Self.title(of: viewModel.autoConnect),
                           selection: $viewModel.autoConnect) {
                    ForEach(AutoConnect.available, id: \.self) { Text(Self.title(of: $0)).tag($0) }
                }
                choiceMenu("Encrypt Files", systemImage: "lock",
                           current: Self.encryptionTitle(viewModel.encryptsFiles),
                           selection: $viewModel.encryptsFiles) {
                    ForEach([true, false], id: \.self) { Text(Self.encryptionTitle($0)).tag($0) }
                }
                choiceMenu("Keep History", systemImage: "clock.arrow.circlepath",
                           current: viewModel.historyRetention.title,
                           selection: $viewModel.historyRetention) {
                    ForEach(HistoryRetention.allCases) { Text($0.title).tag($0) }
                }
            }
            if let onRestorePurchases {
                Section {
                    if let onRemoveAds {
                        Button("Remove Ads", systemImage: "xmark.rectangle") { onRemoveAds() }
                    }
                    Button("Restore Purchases", systemImage: "arrow.clockwise") { onRestorePurchases() }
                }
            }
            Section {
                #if targetEnvironment(macCatalyst)
                // On the Mac a page belongs in the browser.
                Link(destination: AppWebsite.privacyPolicy.url()) {
                    Label("Privacy Policy", systemImage: "lock.shield")
                }
                #else
                Button("Privacy Policy", systemImage: "lock.shield") { onShowPrivacyPolicy() }
                #endif
                Button("Send Feedback", systemImage: "envelope") { onSendFeedback() }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 30, height: 30)
        }
        .menuStyle(.button)
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .pastTransfersQuestion(isPresented: $viewModel.asksToDeleteHistory) { viewModel.deleteAllHistory() }
        .padding(.top, insetFromCorner ? 8 : 0)
        .padding(.trailing, insetFromCorner ? 20 : 0)
    }

    /// A setting as a submenu, with the current choice under its title. Used
    /// for on/off settings too: a toggle in a menu is a lone checkmark that
    /// indents every other row. The inline picker draws the checkmark in a
    /// column of its own, so the choices stay aligned.
    private func choiceMenu<Value: Hashable, Choices: View>(
        _ title: LocalizedStringKey,
        systemImage: String,
        current: String,
        selection: Binding<Value>,
        @ViewBuilder choices: () -> Choices
    ) -> some View {
        Menu {
            Picker(title, selection: selection, content: choices)
                .pickerStyle(.inline)
                .labelsHidden()
        } label: {
            Text(title)
            Text(current)
            Image(systemName: systemImage)
        }
    }

    /// Says between whom, because browsers can't take part in it.
    private static func encryptionTitle(_ isOn: Bool) -> String {
        isOn ? String(localized: "Between Devices with the App", comment: "Encrypt Files choice: files are encrypted when both devices use the app, not when one of them uses a browser")
            : String(localized: "Off")
    }

    /// Says what it connects to instead of "On".
    private static func title(of choice: AutoConnect) -> String {
        switch choice {
        case .known: String(localized: "Known Devices", comment: "Auto-connect choice: connect by itself to devices connected before")
        case .trusted: String(localized: "Trusted Devices", comment: "Auto-connect choice: connect by itself only to devices whose code was compared")
        case .off: String(localized: "Off")
        }
    }
}
