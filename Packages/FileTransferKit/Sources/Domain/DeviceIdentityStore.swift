import Foundation

/// Provides the stable UUID that identifies this device across sessions.
/// Derived from its key, so other devices can check it.
public protocol DeviceIdentityStore {
    /// The device's unique identifier. Guaranteed to be the same value
    /// for every call within a given installation.
    var deviceID: UUID { get }
}
