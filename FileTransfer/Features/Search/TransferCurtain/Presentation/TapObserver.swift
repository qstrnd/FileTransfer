import UIKit

/// Reports every tap inside a view without taking it from anything there. A
/// `UITapGestureRecognizer` wouldn't do: buttons keep their taps from it.
final class TapObserver: UIGestureRecognizer, UIGestureRecognizerDelegate {
    private let onTap: (TapObserver) -> Void
    private var start: CGPoint?

    init(onTap: @escaping (TapObserver) -> Void) {
        self.onTap = onTap
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesEnded = false
        delegate = self
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        start = numberOfTouches == 1 ? location(in: view) : nil
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        if let start {
            let end = location(in: view)
            if hypot(end.x - start.x, end.y - start.y) < 10 { onTap(self) }
        }
        state = .failed
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { state = .failed }
    override func reset() { start = nil }
    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }

    func gestureRecognizer(
        _ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool { true }
}
