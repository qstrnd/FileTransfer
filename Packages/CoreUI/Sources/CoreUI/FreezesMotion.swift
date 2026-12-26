import SwiftUI

extension EnvironmentValues {
    /// True when endless animations (the searching shimmer, the pulsing
    /// rings) should hold still at a fixed, good-looking frame. Scenario mode
    /// sets it, so snapshots and screenshots are the same on every run.
    @Entry public var freezesMotion = false
}
