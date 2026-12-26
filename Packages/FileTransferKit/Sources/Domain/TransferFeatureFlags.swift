import Foundation

/// Compile-time feature flags for the transfer stack — the single place to
/// toggle capabilities while they're being stabilized. Flip a constant and
/// rebuild; no runtime configuration.
public nonisolated enum TransferFeatureFlags {
    /// HTTP data plane as the preferred bulk transport (with direct fallback):
    /// the local-network upload server, Bonjour endpoint resolution, and
    /// media/file routing over HTTP. When off, every payload uses the connection and
    /// no server is started or advertised.
    public static let httpDataPlane = true

    /// Transfer continuation across app backgrounding (background URLSession
    /// uploads, receiver drain under a background task) plus Live Activity
    /// progress on the lock screen / Dynamic Island. When off, uploads use a
    /// regular foreground session, stop() tears the server down immediately,
    /// and no activities are requested.
    public static let backgroundTransferAndLiveActivity = true

    /// Contact sharing (the "Contact" share action). SUSPENDED: the feature is
    /// no longer supported — its entry point is hidden while this is off. Do
    /// not build on it or reintroduce contact-send UI without re-enabling here.
    public static let contactSharing = false

    /// "Send to <last device>" in the ⋯ menu. SUSPENDED: the entry was unclear
    /// among the settings there, so it is hidden while this is off.
    public static let quickResend = false

    /// Trusted devices: comparing a code on both screens, the checkmark, and
    /// connecting only to devices that were compared. SUSPENDED: nothing of it
    /// shows while this is off, and devices trusted before count as known ones.
    public static let trustedDevices = false
}
