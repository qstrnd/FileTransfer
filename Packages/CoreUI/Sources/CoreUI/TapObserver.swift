import UIKit

/// Reports every tap inside a view without taking it from anything there. A
/// `UITapGestureRecognizer` wouldn't do: buttons keep their taps from it.
public final class TapObserver: UIGestureRecognizer, UIGestureRecognizerDelegate {
    private let onTap: (TapObserver) -> Void
    private var start: CGPoint?

    public init(onTap: @escaping (TapObserver) -> Void) {
        self.onTap = onTap
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesEnded = false
        delegate = self
    }

    public override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        start = numberOfTouches == 1 ? location(in: view) : nil
    }

    public override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        if let start {
            let end = location(in: view)
            if hypot(end.x - start.x, end.y - start.y) < 10 { onTap(self) }
        }
        state = .failed
    }

    public override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { state = .failed }
    public override func reset() { start = nil }
    public override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
    public override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }

    public func gestureRecognizer(
        _ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool { true }
}
