import SwiftUI

/// An ad drawn without the ad network: for snapshots, and for builds without
/// Google's SDK. Taps do nothing.
public struct SampleAdCard: UIViewRepresentable {
    public let content: NativeAdContent

    public init(content: NativeAdContent) {
        self.content = content
    }

    public func makeCoordinator() -> Coordinator { Coordinator() }

    public func makeUIView(context: Context) -> UIView {
        let view = AdCardContainer()
        let layout = AdCardLayout(in: view, choices: nil)
        view.onWidthChange = { [content] in layout.show(content, width: $0) }
        context.coordinator.layout = layout
        return view
    }

    public func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.layout?.show(content, width: view.bounds.width)
        (view as? AdCardContainer)?.onWidthChange = { [content, layout = context.coordinator.layout] in
            layout?.show(content, width: $0)
        }
    }

    public final class Coordinator { public var layout: AdCardLayout? }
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
