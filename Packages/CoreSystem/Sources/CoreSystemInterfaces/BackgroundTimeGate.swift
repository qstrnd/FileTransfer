import Foundation

/// Time to go on with transfers after the app left the screen.
@MainActor
public protocol BackgroundTimeGate: AnyObject {
    /// True while a transfer is running. Set it while the app is on screen: the
    /// system doesn't give out time later.
    var hasActiveWork: Bool { get set }
    /// Bytes done of everything that's running, which the system shows and
    /// checks.
    var progress: @MainActor () -> (done: Int64, total: Int64) { get set }
    /// Whether everything that was running got through. The system says so when
    /// the work ends, and mustn't for a transfer that's only paused.
    var isDone: @MainActor () -> Bool { get set }
    /// Told when the system starts showing the progress of the running transfers
    /// itself, and when it stops.
    var onSystemDisplay: (@MainActor (Bool) -> Void)? { get set }
    /// The system woke the app: asks for the usual short time again.
    func renew()
}
