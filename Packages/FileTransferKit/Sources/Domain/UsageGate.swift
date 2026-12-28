/// Counts how the app is used. Which service adds it up is only known to the
/// implementation, so another one can take its place.
@MainActor
public protocol UsageGate: AnyObject {
    /// The person's choice. While it's off nothing is counted, and nothing
    /// about it is kept on the device.
    var isOn: Bool { get set }
    func count(_ event: UsageEvent)
}
