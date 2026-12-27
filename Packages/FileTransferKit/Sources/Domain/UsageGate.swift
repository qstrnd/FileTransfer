/// Counts how the app is used. Which service adds it up is only known to the
/// implementation, so another one can take its place.
@MainActor
public protocol UsageGate: AnyObject {
    func count(_ event: UsageEvent)
}
