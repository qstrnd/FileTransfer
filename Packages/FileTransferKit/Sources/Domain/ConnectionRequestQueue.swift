import Foundation

/// The devices asking to connect. One is shown at a time and stays until it's
/// answered: if another could take its place, a tap meant for the first would
/// let the second one in.
public nonisolated struct ConnectionRequestQueue: Sendable {
    public enum Decision: Equatable, Sendable { case show, wait, refuse }

    /// More devices than this don't ask at once by chance.
    public static let maxWaiting = 4
    /// A device that was turned down this often is refused without asking.
    static let refusalsPerDevice = 3
    /// The same for all together: a device can pretend to be many.
    static let refusalsAltogether = 10
    /// How long a refusal counts.
    static let refusalsCountFor: TimeInterval = 10 * 60
    /// Between two prompts, so a tap doesn't land on the next one.
    public static let pause: Duration = .seconds(1)

    public private(set) var waiting: [Peer] = []
    private var refusals: [(device: String, date: Date)] = []

    public init() {}

    /// - Parameters:
    ///   - shown: the device on screen, if any.
    ///   - isPausing: a prompt was just closed, and another tap may follow.
    public mutating func add(_ peer: Peer, shown: Peer?, isPausing: Bool = false, now: Date = .now) -> Decision {
        refusals.removeAll { now.timeIntervalSince($0.date) > Self.refusalsCountFor }
        guard refusals.count < Self.refusalsAltogether,
              refusals.count(where: { $0.device == Self.name(peer) }) < Self.refusalsPerDevice else { return .refuse }
        guard peer != shown else { return .show }
        // It asks again; its place in the queue stays.
        if let index = waiting.firstIndex(of: peer) {
            waiting[index] = peer
            return .wait
        }
        guard shown != nil || isPausing || !waiting.isEmpty else { return .show }
        guard waiting.count < Self.maxWaiting else { return .refuse }
        waiting.append(peer)
        return .wait
    }

    public mutating func next() -> Peer? { waiting.isEmpty ? nil : waiting.removeFirst() }
    public mutating func remove(_ peer: Peer) { waiting.removeAll { $0 == peer } }
    public mutating func removeAll() { waiting = [] }

    /// The user said no.
    public mutating func turnedDown(_ peer: Peer, now: Date = .now) { refusals.append((Self.name(peer), now)) }
    /// The user let it in after all.
    public mutating func accepted(_ peer: Peer) { refusals.removeAll { $0.device == Self.name(peer) } }

    private static func name(_ peer: Peer) -> String { peer.keyFingerprint ?? peer.id }
}
