// Live Activities (ActivityKit) don't exist on macOS, so this contract is
// excluded from the Mac Catalyst build; the app's activity gate no-ops there.
#if !targetEnvironment(macCatalyst)
import ActivityKit
import Foundation

/// Live Activity contract shared between the app (which starts/updates the
/// activity) and the TransferWidget extension (which renders it).
///
/// `nonisolated` so its ActivityAttributes/Codable conformances are usable
/// from any isolation (both targets build with default MainActor isolation,
/// and ActivityKit touches these values off the main actor).
public nonisolated struct TransferActivityAttributes: ActivityAttributes, Sendable {
    public struct ContentState: Codable, Hashable, Sendable {
        /// 0–1 across the whole batch.
        public var progress: Double
        public var completedItems: Int
        public var phase: Phase

        public init(progress: Double, completedItems: Int, phase: Phase) {
            self.progress = progress
            self.completedItems = completedItems
            self.phase = phase
        }

        public enum Phase: String, Codable, Sendable {
            case sending, receiving, success, failure
        }
    }

    /// Peer display name, e.g. "🦊 Bob".
    public let peerName: String
    public let direction: Direction
    public let totalItems: Int
    /// Batch transferID — stable identity across updates.
    public let transferKey: String

    public init(peerName: String, direction: Direction, totalItems: Int, transferKey: String) {
        self.peerName = peerName
        self.direction = direction
        self.totalItems = totalItems
        self.transferKey = transferKey
    }

    public enum Direction: String, Codable, Sendable {
        case send, receive
    }
}
#endif
