import Foundation

// MARK: - Record

/// An immutable record of a successful connection between this device and a remote peer.
public nonisolated struct ConnectionRecord: Codable, Equatable, Sendable {
    public let deviceID: UUID
    /// Display name at the time of the last connection; stored for human-readable lookup.
    public let displayName: String
    let lastConnected: Date
    /// When this device last sent something to it; nil if it never has.
    /// Optional so records saved before it existed still decode.
    var lastSent: Date? = nil
    /// Fingerprint of the key the device proved when it was accepted. Nil for
    /// a device last connected before keys existed: it has to be accepted again.
    public var keyFingerprint: String? = nil

    public init(
        deviceID: UUID,
        displayName: String,
        lastConnected: Date,
        lastSent: Date? = nil,
        keyFingerprint: String? = nil
    ) {
        self.deviceID = deviceID
        self.displayName = displayName
        self.lastConnected = lastConnected
        self.lastSent = lastSent
        self.keyFingerprint = keyFingerprint
    }
}

// MARK: - Protocol

/// Read/write access to the local history of past peer connections.
/// Implementations must be safe to call from the MainActor.
public protocol ConnectionHistoryStore {
    func hasConnected(to deviceID: UUID) -> Bool
    func record(_ record: ConnectionRecord)
    func allRecords() -> [ConnectionRecord]
}

// MARK: - Convenience

extension ConnectionHistoryStore {
    /// Records a successful connection with `peer`, updating the timestamp if
    /// a record for this device already exists.
    public func record(peer: Peer, connectedAt: Date = .now) {
        guard let id = peer.deviceID else { return }
        let previous = allRecords().first { $0.deviceID == id }
        record(ConnectionRecord(
            deviceID: id,
            displayName: peer.displayName,
            lastConnected: connectedAt,
            lastSent: previous?.lastSent,
            keyFingerprint: peer.keyFingerprint ?? previous?.keyFingerprint
        ))
    }

    /// The key `deviceID` proved when it was last accepted.
    public func keyFingerprint(for deviceID: UUID?) -> String? {
        allRecords().first { $0.deviceID == deviceID }?.keyFingerprint
    }

    /// Makes `deviceID` a stranger again: it needs to be accepted once more.
    public func forgetKey(of deviceID: UUID?) {
        guard var known = allRecords().first(where: { $0.deviceID == deviceID }) else { return }
        known.keyFingerprint = nil
        record(known)
    }

    /// Notes that something was sent to `peers` at `date`, so the most recent
    /// recipient can be offered for a quick resend. Peers without a device ID
    /// (legacy apps) can't be found again and are skipped.
    public func recordSend(to peers: [Peer], at date: Date = .now) {
        let existing = allRecords()
        for peer in peers {
            guard let id = peer.deviceID else { continue }
            let previous = existing.first { $0.deviceID == id }
            record(ConnectionRecord(
                deviceID: id,
                displayName: peer.displayName,
                lastConnected: previous?.lastConnected ?? date,
                lastSent: date,
                keyFingerprint: previous?.keyFingerprint
            ))
        }
    }

    /// The device something was most recently sent to. When one send went to
    /// several devices, the one connected most recently wins.
    public func lastSendRecord() -> ConnectionRecord? {
        allRecords()
            .filter { $0.lastSent != nil }
            .max { ($0.lastSent!, $0.lastConnected) < ($1.lastSent!, $1.lastConnected) }
    }
}
