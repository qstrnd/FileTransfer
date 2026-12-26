import Foundation

/// Opens or shares a link received from another device.
///
/// Callers check `SharedLink.isOpenable` first; only http(s) links reach here,
/// and only after the user tapped Open or Share.
@MainActor
public protocol LinkHandlingGate {
    /// Opens `url` in the default browser.
    func open(_ url: URL)
    /// Shows the share sheet for `url`.
    func share(_ url: URL)
}
