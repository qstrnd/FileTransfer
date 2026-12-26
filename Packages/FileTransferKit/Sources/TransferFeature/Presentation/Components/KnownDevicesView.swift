import Domain
import SwiftUI

/// The devices connected before: trust or forget them.
struct KnownDevicesView: View {
    var devices: KnownDevicesViewModel
    let connectedPeers: [Peer]
    let onTrust: (Peer) -> Void
    let onForget: (ConnectionRecord) -> Void
    let onClose: () -> Void

    @State private var forgetting: ConnectionRecord?

    var body: some View {
        NavigationStack {
            Group {
                if devices.records.isEmpty {
                    ContentUnavailableView("Devices you connect to appear here.", systemImage: "laptopcomputer.and.iphone")
                } else {
                    list
                }
            }
            .navigationTitle("Known Devices")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done", action: onClose) }
            }
        }
    }

    private var list: some View {
        List {
            Section {
                ForEach(devices.records, id: \.deviceID) { record in
                    row(record)
                        .swipeActions {
                            Button("Forget", systemImage: "trash", role: .destructive) { forgetting = record }
                        }
                }
            } footer: {
                if TransferFeatureFlags.trustedDevices {
                    Text("To trust a device, connect to it and compare a code on both screens. Under Auto-connect, you can let only trusted devices connect by themselves.")
                }
            }
        }
        .confirmationDialog(
            Text("Forget \(forgetting?.displayName ?? "")?"),
            isPresented: Binding { forgetting != nil } set: { if !$0 { forgetting = nil } },
            titleVisibility: .visible,
            presenting: forgetting
        ) { record in
            Button("Forget", role: .destructive) { onForget(record) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("It will have to ask before it can connect again.")
        }
    }

    private func row(_ record: ConnectionRecord) -> some View {
        let peer = Peer(displayName: record.displayName, deviceID: record.deviceID)
        let connected = connectedPeers.first { $0 == peer }
        let isTrusted = devices.trusted.contains(record.deviceID)
        return HStack(spacing: 14) {
            Text(peer.emojiComponent).font(.system(size: 30))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(peer.nameComponent).font(.body.weight(.medium))
                    if isTrusted {
                        Image(systemName: "checkmark.seal.fill")
                            .foregroundStyle(Color.accentColor)
                            .accessibilityLabel(Text("Trusted"))
                    }
                }
                Group {
                    if connected != nil {
                        Text("Connected")
                    } else {
                        Text(record.lastConnected, format: .relative(presentation: .named))
                    }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if let connected, !isTrusted, TransferFeatureFlags.trustedDevices {
                Button("Trust") { onTrust(connected) }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
            }
            Menu {
                if isTrusted {
                    Button("Stop Trusting", systemImage: "xmark.seal") { devices.stopTrusting(record.deviceID) }
                }
                Button("Forget", systemImage: "trash", role: .destructive) { forgetting = record }
            } label: {
                Image(systemName: "ellipsis")
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(Text("More"))
        }
        .buttonStyle(.borderless)
    }
}
