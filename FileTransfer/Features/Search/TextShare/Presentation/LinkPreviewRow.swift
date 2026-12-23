import SwiftUI

/// A link shown as a link, not as text: a link symbol, the site's host in
/// bold and the full address below it. Used in the received-link alert and
/// in the pasteboard confirmation. It isn't tappable itself; opening is an
/// explicit button in the alert.
struct LinkPreviewRow: View {
    let url: URL

    private var host: String {
        let host = url.host() ?? url.absoluteString
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "link")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.tint)
                .frame(width: 44, height: 44)
                .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(host)
                    .font(.headline)
                    .lineLimit(1)
                Text(url.absoluteString)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Link: \(url.absoluteString)"))
    }
}

#Preview {
    LinkPreviewRow(url: URL(string: "https://www.apple.com/iphone/compare/?modelList=iphone-17-pro")!)
        .padding()
}
