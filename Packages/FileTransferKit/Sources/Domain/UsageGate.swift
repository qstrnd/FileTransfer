/// Counts how the app is used. Which service adds it up is only known to the
/// implementation, so another one can take its place.
@MainActor
public protocol UsageGate: AnyObject {
    /// The person's choice. While it's off nothing is counted, and what
    /// hadn't been sent yet is dropped.
    var isOn: Bool { get set }
    func count(_ event: UsageEvent)
}
