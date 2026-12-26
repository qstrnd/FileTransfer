import CoreUI
import Domain
import SwiftUI

/// "Browser access": the QR code and address for others to open, or, once
/// someone is on the page, who that is and what they can see.
struct BrowserAccessSheet: View {
    @Bindable var viewModel: BrowserAccessViewModel
    @State private var visitorToRemove: BrowserVisitor?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    if viewModel.showsHelp {
                        help
                    } else {
                        switch viewModel.status {
                        case .on(let address):
                            if viewModel.visitors.isEmpty { invitation(address) } else { compactInvitation(address) }
                            if !viewModel.visitors.isEmpty { visitorList }
                            scopePicker
                            if viewModel.visitors.isEmpty { shareLink(address) }
                            settings
                        case .noNetwork:
                            problem("wifi.slash", "Connect to Wi-Fi", "Join a Wi-Fi network, or turn on Personal Hotspot in Settings.")
                            settings
                        case .failed:
                            problem("exclamationmark.triangle", "Browser access couldn’t start", "Another app may be using the network. Try again in a moment.")
                            Button("Try again") { viewModel.retry() }
                                .buttonStyle(.glassProminent)
                                .controlSize(.large)
                        case .starting, .off:
                            ProgressView().frame(maxWidth: .infinity, minHeight: 320)
                        }
                    }
                }
                .frame(maxWidth: 440)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
                .animation(.snappy(duration: 0.3), value: viewModel.visitors)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(viewModel.showsHelp ? Text("Page not opening?") : Text("Browser access"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if viewModel.showsHelp {
                    ToolbarItem(placement: .cancellationAction) {
                        Button { viewModel.showsHelp = false } label: { Image(systemName: "chevron.backward") }
                            .accessibilityLabel(Text("Show the QR code again"))
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { viewModel.closeSheet() }
                }
            }
        }
    }

    // MARK: - Inviting

    private func invitation(_ address: BrowserAccessAddress) -> some View {
        VStack(spacing: 16) {
            Text("For Android, Windows or any device without the app.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            QRCodeView(text: address.link.absoluteString, size: 236)
            Text("Scan with the other device’s camera")
                .font(.headline)
                .multilineTextAlignment(.center)
            VStack(spacing: 6) {
                Text("Or type this address")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                addressText(address, font: .title3)
                codeText(address)
            }
            HStack(spacing: 6) {
                Text("Same Wi-Fi needed.").foregroundStyle(.secondary)
                Button("Page not opening?") { viewModel.showsHelp = true }
            }
            .font(.subheadline)
        }
    }

    private func compactInvitation(_ address: BrowserAccessAddress) -> some View {
        HStack(spacing: 16) {
            QRCodeView(text: address.link.absoluteString, size: 104)
            VStack(alignment: .leading, spacing: 4) {
                Text("Others can still scan to join")
                    .font(.headline)
                addressText(address, font: .subheadline)
                codeText(address)
            }
            Spacer(minLength: 0)
            ShareLink(item: address.link) {
                Image(systemName: "square.and.arrow.up")
                    .font(.body.weight(.medium))
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .accessibilityLabel(Text("Share link"))
        }
        .padding(14)
        .card()
    }

    private func addressText(_ address: BrowserAccessAddress, font: Font) -> some View {
        Text(verbatim: address.display)
            .font(font.weight(.semibold).monospacedDigit())
            .textSelection(.enabled)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .environment(\.layoutDirection, .leftToRight)
    }

    private func codeText(_ address: BrowserAccessAddress) -> some View {
        Text("Code \(address.code)")
            .font(.subheadline.monospacedDigit())
            .foregroundStyle(.secondary)
    }

    private func shareLink(_ address: BrowserAccessAddress) -> some View {
        ShareLink(item: address.link) {
            Label("Share link", systemImage: "square.and.arrow.up")
                .font(.headline)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.glassProminent)
        .buttonBorderShape(.capsule)
        .controlSize(.extraLarge)
    }

    // MARK: - What visitors see

    private var scopePicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("What they can see").sectionTitle()
            Picker("What they can see", selection: $viewModel.scope) {
                Text("Only what I share").tag(BrowserPageScope.sharedOnly)
                Text("All history").tag(BrowserPageScope.allHistory)
            }
            .pickerStyle(.segmented)
            .controlSize(.large)
            Group {
                switch viewModel.scope {
                case .sharedOnly: Text("They see only what you send while they’re connected.")
                case .allHistory: Text("They see your whole history and can download it. Best for your own devices.")
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Visitors

    private var visitorList: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("In a browser now").sectionTitle()
            VStack(spacing: 0) {
                ForEach(viewModel.visitors) { visitor in
                    if visitor.id != viewModel.visitors.first?.id { Divider().padding(.leading, 68) }
                    HStack(spacing: 12) {
                        EmojiGlyph(emoji: visitor.emoji, size: 22)
                            .frame(width: 40, height: 40)
                            .background(Color(.systemFill), in: Circle())
                        VStack(alignment: .leading, spacing: 2) {
                            Text(visitor.name).font(.body.weight(.medium))
                            description(of: visitor.browser)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        removeButton(visitor)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                }
            }
            .card()
        }
    }

    private func removeButton(_ visitor: BrowserVisitor) -> some View {
        Button("Remove") { visitorToRemove = visitor }
            .foregroundStyle(.red)
            .frame(minHeight: 44)
            // On the button, which the dialog points at.
            .confirmationDialog(
                Text("Remove \(visitor.name)?"),
                isPresented: Binding(get: { visitorToRemove?.id == visitor.id }, set: { if !$0 { visitorToRemove = nil } }),
                titleVisibility: .visible
            ) {
                Button("Remove", role: .destructive) { viewModel.remove(visitor) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The QR code and the address code change, so they can’t come back with the old ones.")
            }
    }

    /// Browser and system names are the same in every language.
    private func description(of browser: BrowserDescription) -> Text {
        switch (browser.browser, browser.system) {
        case (let name?, let system?):
            Text("\(name) on \(system)", comment: "A browser and the system it runs on, e.g. Chrome on Windows")
        case (let name?, nil): Text(verbatim: name)
        case (nil, let system?): Text(verbatim: system)
        case (nil, nil): Text("Browser")
        }
    }

    // MARK: - Settings

    private var settings: some View {
        VStack(spacing: 16) {
            Toggle("Turn on when the app opens", isOn: $viewModel.startsWithApp)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .card()
            Group {
                if viewModel.visitors.isEmpty, !viewModel.startsWithApp {
                    Text("Turns off by itself after 10 minutes if nobody joins.")
                } else {
                    Text("Keep FileTransfer open while you share.")
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            // Until someone joins there is nothing to stop: the page closes by
            // itself, or stays because the switch above says so.
            if !viewModel.visitors.isEmpty {
                Button(role: .destructive) { viewModel.stopSharing() } label: {
                    Text("Stop sharing")
                        .font(.headline)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.capsule)
                .controlSize(.extraLarge)
            }
        }
    }

    // MARK: - Help

    private var help: some View {
        VStack(alignment: .leading, spacing: 20) {
            tip("wifi", "Use the same Wi-Fi", "Check that the other device isn’t on mobile data or a guest network.")
            tip("lock.shield", "Turn off VPN", "A VPN on either device can hide them from each other.")
            tip("personalhotspot", "Try Personal Hotspot", "Some office and hotel networks keep devices apart. Turn on Personal Hotspot in Settings, connect the other device to it, then come back here.")
            Button { viewModel.showsHelp = false } label: {
                Text("Show the QR code again")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.extraLarge)
            .padding(.top, 8)
        }
        .padding(.top, 8)
    }

    private func tip(_ symbol: String, _ title: LocalizedStringKey, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(Color.accentColor)
                .frame(width: 36)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(text).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    private func problem(_ symbol: String, _ title: LocalizedStringKey, _ text: LocalizedStringKey) -> some View {
        VStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
            Text(title).font(.title3.bold())
            Text(text).foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, minHeight: 280)
    }
}

private extension View {
    func card() -> some View {
        frame(maxWidth: .infinity)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

private extension Text {
    func sectionTitle() -> some View {
        font(.footnote.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 4)
    }
}
