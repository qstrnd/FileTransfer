import Foundation

// MARK: - Record

/// An immutable record of a successful connection between this device and a remote peer.
public nonisolated struct ConnectionRecord: Codable, Equatable, Sendable {
    public let deviceID: UUID
    /// Display name at the time of the last connection; stored for human-readable lookup.
    public let displayName: String
    public let lastConnected: Date
    /// When this device last sent something to it; nil if it never has.
    /// Optional so records saved before it existed still decode.
    public var lastSent: Date? = nil
    /// Fingerprint of the key the device proved when it was accepted. Nil for
    /// a device last connected before keys existed: it has to be accepted again.
    public var keyFingerprint: String? = nil
    /// The code was compared on both screens while it proved this key.
    /// Optional so records saved before it existed still decode.
    var isTrusted: Bool? = nil
    /// What earlier versions called it. Widgets and shortcuts set up back then
    /// still ask for it by these.
    public var earlierIDs: [UUID]? = nil

    public init(
        deviceID: UUID,
        displayName: String,
        lastConnected: Date,
        lastSent: Date? = nil,
        keyFingerprint: String? = nil,
        isTrusted: Bool? = nil,
        earlierIDs: [UUID]? = nil
    ) {
        self.deviceID = deviceID
        self.displayName = displayName
        self.lastConnected = lastConnected
        self.lastSent = lastSent
        self.keyFingerprint = keyFingerprint
        self.isTrusted = isTrusted
        self.earlierIDs = earlierIDs
    }
}

extension ConnectionRecord {
    /// The same device under the ID its key gives it. Earlier versions made up
    /// a random one.
    public var withIDFromKey: ConnectionRecord {
        guard let id = keyFingerprint.flatMap(UUID.init(deviceKey:)), id != deviceID else { return self }
        return ConnectionRecord(
            deviceID: id, displayName: displayName, lastConnected: lastConnected, lastSent: lastSent,
            keyFingerprint: keyFingerprint, isTrusted: isTrusted, earlierIDs: (earlierIDs ?? []) + [deviceID])
    }

    public func wasCalled(_ id: UUID) -> Bool { id == deviceID || earlierIDs?.contains(id) == true }

    public var untrusted: ConnectionRecord {
        var copy = self
        copy.isTrusted = nil
        return copy
    }
}

// MARK: - Protocol

/// Read/write access to the local history of past peer connections.
/// Implementations must be safe to call from the MainActor.
public protocol ConnectionHistoryStore {
    func hasConnected(to deviceID: UUID) -> Bool
    func record(_ record: ConnectionRecord)
    func allRecords() -> [ConnectionRecord]
    /// Forgets the device altogether.
    func remove(_ deviceID: UUID)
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
            keyFingerprint: peer.keyFingerprint ?? previous?.keyFingerprint,
            // Trust belongs to the key, not to the name or the ID.
            isTrusted: peer.keyFingerprint == nil || peer.keyFingerprint == previous?.keyFingerprint ? previous?.isTrusted : nil,
            earlierIDs: previous?.earlierIDs
        ))
    }

    /// The key `deviceID` proved when it was last accepted.
    public func keyFingerprint(for deviceID: UUID?) -> String? {
        allRecords().first { $0.deviceID == deviceID }?.keyFingerprint
    }

    public func isTrusted(_ deviceID: UUID?) -> Bool {
        allRecords().first { $0.deviceID == deviceID }.map { $0.isTrusted == true && $0.keyFingerprint != nil } ?? false
    }

    /// Trusts `peer` with the key it has proved. False when that isn't the key
    /// on record.
    public func trust(_ peer: Peer) -> Bool {
        guard let key = peer.keyFingerprint, var known = allRecords().first(where: { $0.deviceID == peer.deviceID }),
              known.keyFingerprint == key else { return false }
        known.isTrusted = true
        record(known)
        return true
    }

    /// Makes `deviceID` a stranger again: it needs to be accepted once more.
    public func forgetKey(of deviceID: UUID?) {
        guard var known = allRecords().first(where: { $0.deviceID == deviceID }) else { return }
        known.keyFingerprint = nil
        known.isTrusted = nil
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
                keyFingerprint: previous?.keyFingerprint,
                isTrusted: previous?.isTrusted,
                earlierIDs: previous?.earlierIDs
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
