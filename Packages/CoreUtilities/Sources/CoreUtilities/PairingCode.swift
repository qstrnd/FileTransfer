import Foundation

/// The 4-digit code for people who type the address, and the limit on guessing
/// it. There are only 10,000 codes, so after a few wrong ones the code changes
/// and everyone waits, longer each time.
public nonisolated struct PairingCode: Sendable {
    public enum Answer: Equatable, Sendable {
        case accepted
        case wrong
        /// No code is accepted for this many more seconds.
        case locked(seconds: Int)
    }

    static let attemptsBeforeLock = 5
    static let firstLock: TimeInterval = 30
    static let longestLock: TimeInterval = 600

    public private(set) var value = Self.random()
    private var failures = 0
    private var locks = 0
    private var lockedUntil: Date?

    public init() {}

    public mutating func check(_ attempt: String, now: Date = .now) -> Answer {
        if let lockedUntil, now < lockedUntil {
            return .locked(seconds: Int(lockedUntil.timeIntervalSince(now).rounded(.up)))
        }
        lockedUntil = nil
        if attempt == value {
            failures = 0
            locks = 0
            return .accepted
        }
        failures += 1
        guard failures >= Self.attemptsBeforeLock else { return .wrong }
        failures = 0
        let wait = min(Self.longestLock, Self.firstLock * pow(2, Double(locks)))
        locks += 1
        lockedUntil = now.addingTimeInterval(wait)
        value = Self.random()
        return .locked(seconds: Int(wait))
    }

    private static func random() -> String {
        String(format: "%04d", Int.random(in: 0..<10_000))
    }
}

/// Unguessable values for links and visitor sessions.
public nonisolated enum AccessToken {
    /// Lowercase letters and digits that can't be confused (no 0/o, 1/l/i).
    private static let alphabet = Array("abcdefghjkmnpqrstuvwxyz23456789")

    /// 5 bits per character, near enough: 16 make a link, 40 a session.
    public static func make(length: Int) -> String {
        String((0..<length).map { _ in alphabet.randomElement()! })
    }

    /// Takes the same time however much of `a` is right.
    public static func matches(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        guard x.count == y.count, !x.isEmpty else { return false }
        return zip(x, y).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }
}
