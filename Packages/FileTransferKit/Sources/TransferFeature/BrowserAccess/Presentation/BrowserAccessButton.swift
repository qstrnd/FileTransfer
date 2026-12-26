import CoreUI
import SwiftUI

/// The round QR button: on the hero bubble, or beside the ⋯ button where the
/// hero is a slim bar. Solid while someone is on the page.
struct BrowserAccessButton: View {
    var viewModel: BrowserAccessViewModel
    var size: CGFloat = 46

    var body: some View {
        let isInUse = !viewModel.visitors.isEmpty
        Button { viewModel.openSheet() } label: {
            Image(systemName: "qrcode")
                .font(.system(size: size * 0.43, weight: .medium))
                .foregroundStyle(isInUse ? Color(uiColor: .onAccent) : Color.accentColor)
                .glassBubble(diameter: size, tint: isInUse ? .accentColor : nil)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Browser access"))
        .accessibilityIdentifier("browserAccess.button")
    }
}

/// Presents the sheet when its view model asks for it.
struct BrowserAccessPresenter: ViewModifier {
    var viewModel: BrowserAccessViewModel?

    func body(content: Content) -> some View {
        content.sheet(isPresented: Binding(
            get: { viewModel?.isSheetOpen ?? false },
            set: { if !$0 { viewModel?.closeSheet() } }
        )) {
            if let viewModel { BrowserAccessSheet(viewModel: viewModel) }
        }
    }
}
