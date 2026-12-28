#if DEBUG
import Domain

/// Shows the switch below the permissions and counts nothing.
final class ScenarioUsageGate: UsageGate {
    var isOn = true
    func count(_ event: UsageEvent) {}
}
#endif
