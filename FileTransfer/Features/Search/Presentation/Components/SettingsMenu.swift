import SwiftUI

/// The ⋯ overflow button at the top of SearchView, grouped by what the rows are
/// for: sending again, the profile, behaviour settings, and purchases.
///
/// The toggle-able settings live in `SettingsMenuViewModel`; the profile
/// shortcut is a plain navigation callback owned by the screen.
struct SettingsMenu: View {
    @Bindable var viewModel: SettingsMenuViewModel
    var onEditProfile: () -> Void
    /// Display name ("🦊 Clever Fox") of the device something was last sent
    /// to. Shows "Send to <name>" at the top when set.
    var lastRecipientName: String? = nil
    var onQuickResend: () -> Void = {}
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
            }
            Section {
                Toggle("Auto-connect", systemImage: "link", isOn: $viewModel.autoConnectOnStartup)
                // The current choice shows under the title. An inline picker
                // draws the checkmark in a column of its own, so the choices
                // stay aligned.
                Menu {
                    Picker("Keep History", selection: $viewModel.historyRetention) {
                        ForEach(HistoryRetention.allCases) { retention in
                            Text(retention.title).tag(retention)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } label: {
                    Text("Keep History")
                    Text(viewModel.historyRetention.title)
                    Image(systemName: "clock.arrow.circlepath")
                }
            }
            if let onRestorePurchases {
                Section {
                    Button("Restore Purchases", systemImage: "arrow.clockwise") { onRestorePurchases() }
                }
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
        .padding(.top, insetFromCorner ? 8 : 0)
        .padding(.trailing, insetFromCorner ? 20 : 0)
    }
}
