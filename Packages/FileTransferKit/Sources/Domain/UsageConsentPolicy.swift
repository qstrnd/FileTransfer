/// Whether counting starts on, before the person has chosen.
///
/// In the EU and EEA, keeping even anonymous statistics on a device can need a
/// yes first. A switch that starts on isn't one, so there it starts off.
/// France, Spain and Italy allow anonymous statistics that people can object
/// to. See docs/usage-statistics.md.
public nonisolated enum UsageConsentPolicy {
    private static let needsYes: Set<String> = [
        "AT", "BE", "BG", "CY", "CZ", "DE", "DK", "EE", "FI", "GR", "HR", "HU", "IE", "IS", "LI",
        "LT", "LU", "LV", "MT", "NL", "NO", "PL", "PT", "RO", "SE", "SI", "SK",
    ]

    /// - Parameter region: Of the device's settings, such as "DE". Nil is
    ///   treated like the strictest.
    public static func startsOn(region: String?) -> Bool {
        guard let region else { return false }
        return !needsYes.contains(region.uppercased())
    }
}
