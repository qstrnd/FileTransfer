import CoreNetworking

extension DeviceCertificate {
    /// This installation's certificate, the proof of who it is to other devices.
    public static let device: DeviceCertificate = load(service: "com.qstrnd.FileTransfer.identity", name: "FileTransfer")
}
