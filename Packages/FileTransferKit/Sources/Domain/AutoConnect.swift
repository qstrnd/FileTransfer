/// Which devices connect without anyone tapping or accepting.
public nonisolated enum AutoConnect: String, CaseIterable, Sendable {
    /// Every device accepted before.
    case known
    /// Only devices whose code was compared on both screens.
    case trusted
    case off

    /// The choices to offer.
    public static var available: [AutoConnect] {
        allCases.filter { $0 != .trusted || TransferFeatureFlags.trustedDevices }
    }

    /// The choice to go by when `stored` was made. Without trusted devices,
    /// "only trusted" lets nobody in unasked, as no more devices should connect
    /// by themselves than the person allowed.
    public static func effective(_ stored: AutoConnect) -> AutoConnect {
        available.contains(stored) ? stored : .off
    }
}
