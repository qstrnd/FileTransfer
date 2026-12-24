import SwiftUI

/// An ad drawn without the ad network: for snapshots, and for builds without
/// Google's SDK. Taps do nothing.
struct SampleAdCard: UIViewRepresentable {
    let content: NativeAdContent

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let view = AdCardContainer()
        let layout = AdCardLayout(in: view, choices: nil)
        view.onWidthChange = { [content] in layout.show(content, width: $0) }
        context.coordinator.layout = layout
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.layout?.show(content, width: view.bounds.width)
        (view as? AdCardContainer)?.onWidthChange = { [content, layout = context.coordinator.layout] in
            layout?.show(content, width: $0)
        }
    }

    final class Coordinator { var layout: AdCardLayout? }
}

private final class AdCardContainer: UIView {
    var onWidthChange: ((CGFloat) -> Void)?
    private var lastWidth: CGFloat = 0

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width != lastWidth else { return }
        lastWidth = bounds.width
        onWidthChange?(lastWidth)
    }
}
