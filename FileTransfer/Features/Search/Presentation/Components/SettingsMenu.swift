import SwiftUI

/// The ⋯ overflow button at the top of SearchView: a shortcut to edit the
/// profile plus the transfer-history retention picker.
///
/// The toggle-able settings live in `SettingsMenuViewModel`; the profile
/// shortcut is a plain navigation callback owned by the screen.
struct SettingsMenu: View {
    @Bindable var viewModel: SettingsMenuViewModel
    var onUpdateProfile: () -> Void
    var onSendLogs: () -> Void = {}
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
            Button("Update Profile") { onUpdateProfile() }
            Toggle("Auto-connect On Startup", isOn: $viewModel.autoConnectOnStartup)
            Button("Send Logs…", systemImage: "doc.text.magnifyingglass") { onSendLogs() }
            Section("Keep Transfer History") {
                ForEach(HistoryRetention.allCases) { retention in
                    Button {
                        viewModel.historyRetention = retention
                    } label: {
                        if viewModel.historyRetention == retention {
                            Label(retention.title, systemImage: "checkmark")
                        } else {
                            Text(retention.title)
                        }
                    }
                }
            }
            if let onRestorePurchases {
                Button("Restore Purchases") { onRestorePurchases() }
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
