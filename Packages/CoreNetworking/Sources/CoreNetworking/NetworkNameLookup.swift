import Foundation

/// The reverse lookup of an address: answered by the router, or over Bonjour
/// by the device itself.
public nonisolated struct NetworkNameLookup: Sendable {
    /// How long to wait for an answer, in seconds.
    var patience: TimeInterval = 1

    public init(patience: TimeInterval = 1) {
        self.patience = patience
    }

    public func name(ofDeviceAt address: String) async -> String? {
        await withCheckedContinuation { continuation in
            let answer = Once(continuation)
            // The system's call blocks, and can't be told to stop early.
            DispatchQueue.global(qos: .userInitiated).async { answer.give(Self.lookUp(address)) }
            DispatchQueue.global().asyncAfter(deadline: .now() + patience) { answer.give(nil) }
        }
    }

    private static func lookUp(_ address: String) -> String? {
        var hints = addrinfo()
        hints.ai_flags = AI_NUMERICHOST
        var found: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(address, nil, &hints, &found) == 0, let found else { return nil }
        defer { freeaddrinfo(found) }
        var name = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        guard getnameinfo(found.pointee.ai_addr, found.pointee.ai_addrlen, &name, socklen_t(name.count), nil, 0, NI_NAMEREQD) == 0
        else { return nil }
        return String(decoding: name.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
    }

    /// The first answer counts.
    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<String?, Never>?

        init(_ continuation: CheckedContinuation<String?, Never>) { self.continuation = continuation }

        func give(_ name: String?) {
            let waiting = lock.withLock { defer { continuation = nil }; return continuation }
            waiting?.resume(returning: name)
        }
    }
}
