import CoreNetworking
import Domain
import Foundation

extension DeviceCertificate {
    private static let store = DeviceCertificateStore(
        storage: KeychainDeviceKey(service: "com.qstrnd.FileTransfer.identity"), name: "FileTransfer")

    /// This installation's certificate, the proof of who it is to other
    /// devices. Nil before the device was unlocked for the first time since it
    /// started; asked again, it's there once that happened.
    public static var device: DeviceCertificate? { store.certificate }

    /// The ID other devices know this one by.
    public nonisolated var deviceID: UUID { UUID(deviceKey: fingerprint)! }
}

/// Takes this device's ID from its key.
public final class KeyDeviceIdentityStore: DeviceIdentityStore {
    /// While the key can't be read, nothing connects either.
    private let placeholder = UUID()

    public init() {}

    public var deviceID: UUID { DeviceCertificate.device?.deviceID ?? placeholder }
}
