import SwiftUI
import UIKit

/// Static (non-animated) replacement for `SearchingText`, shown when the
/// self-discovery probe can't confirm local network access. The probe can't
/// tell Local Network permission being off from Wi-Fi being off (see
/// `LocalNetworkAccessChecker`), so the copy names both. Wi-Fi has to be on, but
/// not joined to a network: devices also find each other directly. It's only
/// shown once the search itself has found zero peers too.
struct LocalNetworkAccessNotice: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Can't reach\nother devices")
                .font(.system(size: 30, weight: .bold))
                .multilineTextAlignment(.leading)
                .foregroundStyle(.secondary)

            Text("Turn on **Local Network** for FileTransfer in Settings, and check that Wi-Fi is on.")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            Button {
                guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                UIApplication.shared.open(url)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "gearshape")
                    Text("Open FileTransfer in Settings")
                }
                .font(.footnote.weight(.medium))
                .foregroundStyle(.blue)
            }
            .buttonStyle(.plain)
        }
    }
}

// MARK: - Previews

#Preview {
    ZStack {
        Color(.systemGroupedBackground).ignoresSafeArea()
        VStack {
            Spacer()
            LocalNetworkAccessNotice()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24)
            Spacer()
            Spacer()
        }
    }
}
