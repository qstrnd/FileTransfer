#if DEBUG
import Domain

/// Shows the switch in the ⋯ menu and counts nothing.
final class ScenarioUsageGate: UsageGate {
    var isOn = true
    func count(_ event: UsageEvent) {}
}
#endif
