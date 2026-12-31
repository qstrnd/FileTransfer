import Foundation

/// What an upload arrives on: a connection to the server, or a stream of the
/// connection between the two devices. It reads the same either way.
public nonisolated protocol UploadConnection: AnyObject, Sendable {
    /// Whether an answer can get lost when it's closed right after.
    var losesAnswers: Bool { get }
    /// Whether nobody else on the network can read it.
    var isEncrypted: Bool { get }
    /// Everything is reported on `queue`.
    func start(on queue: DispatchQueue)
    /// Replaces the one before. The reason is nil when it was cancelled here.
    func onEnd(_ handler: @escaping @Sendable (_ reason: String?) -> Void)
    func receive(atMost count: Int, _ handler: @escaping @Sendable (_ data: Data?, _ isComplete: Bool, _ error: String?) -> Void)
    func send(_ data: Data, isLast: Bool, _ done: @escaping @Sendable () -> Void)
    func cancel()
}

extension UploadConnection {
    public nonisolated var isEncrypted: Bool { true }
}
