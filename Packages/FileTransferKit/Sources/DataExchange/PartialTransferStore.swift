import CoreUtilities
import CryptoKit
import Domain
import Foundation
import OSLog

/// Everything that is arriving over HTTP, on disk: the files, and which bytes
/// of them are there. A dropped connection, a suspended app or a restart loses
/// nothing that was written.
///
/// One folder per batch, named after its sender and ID, holds the files and a
/// `state.json`, plus `arrived.jsonl` with the items that were completed since
/// that was written. Thread-safe: each connection writes from its own queue, and
/// several can fill the same file at once.
public nonisolated final class PartialTransferStore: @unchecked Sendable {
    private static let log = Logger(subsystem: "com.qstrnd.FileTransfer", category: "PartialTransfers")

    /// What to do with an upload that is about to arrive.
    public enum Reception {
        /// Write it to this file. `earlier` is set for the first upload of a
        /// batch since it was last announced: the items that are already here.
        case write(URL, earlier: [Finished]?)
        case alreadyComplete
        /// The sender can go on where it broke off, and should.
        case hasPart
        /// It doesn't belong to the batch it names.
        case refused
    }

    /// An item that arrived in full, as a file of its own to hand over.
    public struct Finished: Sendable {
        public let info: IncomingTransferItemInfo
        public let sender: TransferHTTPHeaders.Sender
        public let url: URL

        public init(info: IncomingTransferItemInfo, sender: TransferHTTPHeaders.Sender, url: URL) {
            self.info = info
            self.sender = sender
            self.url = url
        }
    }

    private let folder: URL
    private let lock = NSLock()
    private var transfers: [String: PartialTransfer] = [:]
    /// Batches the app has heard of since it started.
    private var announced: Set<String> = []
    /// Items whose bytes are all here and whose checksum is being computed.
    private var checking: Set<String> = []
    private var unsaved: [String: Int64] = [:]
    /// Batches about to be written down.
    private var due: Set<String> = []
    private static let saveEvery: Int64 = 16 << 20

    public static let shared = PartialTransferStore(
        folder: URL.applicationSupportDirectory.appending(path: "Incoming", directoryHint: .isDirectory))

    public init(folder: URL) {
        self.folder = folder
        var place = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? place.setResourceValues(values)
        load()
    }

    // MARK: - Arriving

    /// - Parameter part: nil when the body is the whole file.
    public func begin(
        _ info: IncomingTransferItemInfo, from sender: TransferHTTPHeaders.Sender,
        sha256Hex: String?, size: Int64, part: FilePart?, canResume: Bool, tokenDigest: String?
    ) throws -> Reception {
        try lock.withLock {
            let key = Self.key(info.transferID, sender.deviceID)
            var transfer = transfers[key]
                ?? PartialTransfer(id: info.transferID, senderID: sender.deviceID, senderName: sender.displayName, lastChange: .now)
            if let known = transfer.items[info.itemKey], known.isComplete { return .alreadyComplete }
            guard transfer.takes(info) else { return .refused }
            try FileManager.default.createDirectory(at: place(key), withIntermediateDirectories: true)
            let url = file(info, key)

            var item = PartialTransfer.Item(info: info, sha256Hex: sha256Hex, size: size)
            if let known = transfer.items[info.itemKey], known.size == size,
               known.sha256Hex == nil || sha256Hex == nil || known.sha256Hex == sha256Hex,
               FileManager.default.fileExists(atPath: url.path) {
                item = known
                item.sha256Hex = known.sha256Hex ?? sha256Hex
                if part == nil, item.received.count > 0 {
                    if canResume { return .hasPart }
                    // It starts over, so what's here may be overwritten.
                    item.received = ByteRangeSet()
                    item.arrivedSHA256Hex = nil
                }
            } else {
                // Creates it empty, also when another file was here.
                guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
            }
            transfer.items[info.itemKey] = item
            if let tokenDigest { transfer.tokens.insert(tokenDigest) }
            transfer.lastChange = .now

            // A Live Photo's video belongs to its photo, which announces the batch.
            var earlier: [Finished]?
            if info.kind != .livePhotoVideo, announced.insert(key).inserted {
                earlier = finished(transfer, key)
            }
            let isNew = transfers[key] == nil
            transfers[key] = transfer
            if isNew { save(key) } else { saveSoon(key) }
            return .write(url, earlier: earlier)
        }
    }

    /// Notes bytes that were written, and returns how many of the item are here.
    public func add(_ range: Range<Int64>, to itemKey: String, from senderID: UUID) -> Int64 {
        lock.withLock {
            let key = Self.key(itemKey, senderID)
            guard transfers[key]?.items[itemKey] != nil else { return 0 }
            transfers[key]!.items[itemKey]!.received.insert(range)
            transfers[key]!.lastChange = .now
            unsaved[key, default: 0] += Int64(range.count)
            if unsaved[key]! >= Self.saveEvery { save(key) }
            return transfers[key]!.items[itemKey]!.received.count
        }
    }

    /// Forgets bytes that turned out to be damaged.
    public func remove(_ range: Range<Int64>, from itemKey: String, of senderID: UUID) {
        lock.withLock {
            let key = Self.key(itemKey, senderID)
            transfers[key]?.items[itemKey]?.received.remove(range)
            transfers[key]?.items[itemKey]?.arrivedSHA256Hex = nil
            save(key)
        }
    }

    /// Writes down how far an upload got that ended early.
    public func pause(_ itemKey: String, from senderID: UUID) {
        lock.withLock { save(Self.key(itemKey, senderID)) }
    }

    /// A file whose bytes are all here.
    struct Unchecked: Equatable, Sendable {
        let url: URL
        let sha256Hex: String
        /// Nil when the file has to be read to find out.
        let arrivedSHA256Hex: String?
    }

    enum Check: Equatable {
        case now(Unchecked)
        /// The sender still has to say what's right.
        case later
        /// Bytes are missing, or someone else is at it.
        case no
    }

    /// The whole file to check, once, when the last of its bytes is here.
    /// - Parameter arrived: checksum of the file as it came in, if it came in one go.
    func takeForChecking(_ itemKey: String, from senderID: UUID, arrived: String? = nil) -> Check {
        lock.withLock {
            let key = Self.key(itemKey, senderID)
            guard transfers[key]?.items[itemKey] != nil else { return .no }
            if let arrived { transfers[key]!.items[itemKey]!.arrivedSHA256Hex = arrived }
            return check(itemKey, key)
        }
    }

    /// Call with the lock held.
    private func check(_ itemKey: String, _ key: String) -> Check {
        guard let item = transfers[key]?.items[itemKey], !item.isComplete,
              item.received.missing(of: item.size).ranges.isEmpty else { return .no }
        guard let digest = item.sha256Hex else {
            save(key)
            return .later
        }
        guard checking.insert(key + itemKey).inserted else { return .no }
        return .now(Unchecked(url: file(item.info, key), sha256Hex: digest, arrivedSHA256Hex: item.arrivedSHA256Hex))
    }

    /// The result of the check. A file that didn't pass is dropped and has to
    /// come again.
    func checked(_ itemKey: String, from senderID: UUID, isRight: Bool) -> Finished? {
        lock.withLock {
            let key = Self.key(itemKey, senderID)
            checking.remove(key + itemKey)
            guard let transfer = transfers[key], let item = transfer.items[itemKey] else { return nil }
            guard isRight, let result = copy(item.info, transfer, key) else {
                transfers[key]!.items[itemKey] = nil
                try? FileManager.default.removeItem(at: file(item.info, key))
                save(key)
                return nil
            }
            transfers[key]!.items[itemKey]!.isComplete = true
            // Before the sender is told: it won't send this one again.
            noteArrival(of: transfers[key]!.items[itemKey]!, key)
            return result
        }
    }

    // MARK: - Asking

    enum Answer: Equatable {
        case complete
        case missing(ByteRangeSet)
        /// All here, but the checksum isn't known yet.
        case checking
        /// All here, and with this question it can be checked.
        case unchecked(Unchecked)
    }

    func missing(of itemKey: String, sha256Hex: String, size: Int64, from senderID: UUID) -> Answer {
        lock.withLock {
            let key = Self.key(itemKey, senderID)
            if checking.contains(key + itemKey) { return .checking }
            guard let item = transfers[key]?.items[itemKey], item.sha256Hex ?? sha256Hex == sha256Hex, item.size == size else {
                return .missing(ByteRangeSet([0..<size]))
            }
            if item.sha256Hex == nil {
                transfers[key]!.items[itemKey]!.sha256Hex = sha256Hex
                saveSoon(key)
            }
            if case .now(let unchecked) = check(itemKey, key) { return .unchecked(unchecked) }
            return item.isComplete ? .complete : .missing(item.received.missing(of: size))
        }
    }

    public func isAuthorized(token: String?, for transferID: String, from senderID: UUID) -> Bool {
        guard let token else { return false }
        return lock.withLock { transfers[Self.key(transferID, senderID)]?.tokens.contains(UploadProof.digest(of: token)) ?? false }
    }

    /// What's left of the tokens the batch was sent with, see `UploadProof`.
    func tokenDigests(for transferID: String, from senderID: UUID) -> Set<String> {
        lock.withLock { transfers[Self.key(transferID, senderID)]?.tokens ?? [] }
    }

    /// Its name when the batch began, for when it isn't connected.
    func senderName(of transferID: String, from senderID: UUID) -> String? {
        lock.withLock { transfers[Self.key(transferID, senderID)]?.senderName }
    }

    /// Bytes of an item that are here, for the free space the rest needs.
    public func receivedCount(of itemKey: String, from senderID: UUID) -> Int64 {
        lock.withLock { transfers[Self.key(itemKey, senderID)]?.items[itemKey]?.received.count ?? 0 }
    }

    public func isWhole(_ transferID: String, from senderID: UUID) -> Bool {
        lock.withLock { transfers[Self.key(transferID, senderID)]?.isWhole ?? false }
    }

    // MARK: - Batches

    /// The batch was handed over: its files aren't needed here any more.
    public func finish(_ transferID: String, from senderID: UUID) {
        lock.withLock {
            let key = Self.key(transferID, senderID)
            guard let transfer = transfers[key] else { return }
            transfers[key]!.isFinished = true
            for item in transfer.items.values { try? FileManager.default.removeItem(at: file(item.info, key)) }
            save(key)
        }
    }

    public func discard(_ transferID: String, from senderID: UUID) {
        lock.withLock { forget(Self.key(transferID, senderID)) }
    }

    /// The next item of the batch announces it again. False when nothing of it
    /// is kept.
    public func setAside(_ transferID: String) -> Bool {
        lock.withLock {
            let keys = transfers.filter { $0.value.id == transferID && !$0.value.isFinished }.keys
            announced.subtract(keys)
            return !keys.isEmpty
        }
    }

    func forgetTokens(of senderID: UUID) {
        lock.withLock {
            for key in transfers.filter({ $0.value.senderID == senderID }).keys {
                transfers[key]!.tokens = []
                save(key)
            }
        }
    }

    /// Batches that were all here but never handed over: the app was ended
    /// just then. Counts as announcing them.
    func takeLeftOver() -> [[Finished]] {
        lock.withLock {
            transfers.filter { $0.value.isWhole && !$0.value.isFinished && !announced.contains($0.key) }.map { key, transfer in
                announced.insert(key)
                return finished(transfer, key)
            }
        }
    }

    func removeExpired(now: Date = .now) {
        lock.withLock {
            for key in transfers.filter({ $0.value.isExpired(now: now) }).keys {
                Self.log.info("dropping an unfinished batch nothing came of for a day")
                forget(key)
            }
        }
    }

    // MARK: - Disk (call with the lock held)

    /// Item keys start with the batch's ID.
    private static func key(_ transferIDOrItemKey: String, _ senderID: UUID) -> String {
        "\(senderID.uuidString)_\(transferIDOrItemKey.prefix { $0 != "/" })"
    }


    private func place(_ key: String) -> URL { folder.appending(path: key, directoryHint: .isDirectory) }

    private func file(_ info: IncomingTransferItemInfo, _ key: String) -> URL {
        place(key).appending(path: "\(info.index)_\(info.kind.rawValue).\(info.fileExtension)")
    }

    private func finished(_ transfer: PartialTransfer, _ key: String) -> [Finished] {
        transfer.items.values.filter(\.isComplete).sorted { $0.info.index < $1.info.index }
            .compactMap { copy($0.info, transfer, key) }
    }

    /// Shares its storage with the original, so it takes no time or room. The
    /// original stays until the batch is whole.
    private func copy(_ info: IncomingTransferItemInfo, _ transfer: PartialTransfer, _ key: String) -> Finished? {
        let kindTag = info.kind == .livePhotoVideo ? "_lpv" : ""
        let url = FileManager.default.temporaryDirectory.appending(
            path: "\(LeftoverFiles.fromDevice)\(info.transferID)_\(info.index)\(kindTag)_\(UUID().uuidString.prefix(8)).\(info.fileExtension)")
        do { try FileManager.default.copyItem(at: file(info, key), to: url) } catch {
            Self.log.error("couldn't hand over an item: \(error.localizedDescription, privacy: .public)")
            return nil
        }
        return Finished(info: info, sender: .init(deviceID: transfer.senderID, displayName: transfer.senderName), url: url)
    }

    /// For steps the sender would only repeat, should the app end before.
    /// Each note is about the whole batch, which can have thousands of files.
    private func saveSoon(_ key: String) {
        guard due.insert(key).inserted else { return }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.lock.withLock { if self?.due.contains(key) == true { self?.save(key) } }
        }
    }

    private func journal(_ key: String) -> URL { place(key).appending(path: "arrived.jsonl") }

    /// One line, where writing down the whole batch for each of its files would
    /// take longer than receiving them.
    private func noteArrival(of item: PartialTransfer.Item, _ key: String) {
        do {
            let line = try JSONEncoder().encode(item) + Data("\n".utf8)
            let url = journal(key)
            if !FileManager.default.fileExists(atPath: url.path) {
                guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
            }
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: line)
            saveSoon(key)
        } catch {
            save(key)
        }
    }

    private func save(_ key: String) {
        due.remove(key)
        unsaved[key] = 0
        guard let transfer = transfers[key] else { return }
        do {
            try JSONEncoder().encode(transfer).write(to: place(key).appending(path: "state.json"), options: .atomic)
            // Included now.
            try? FileManager.default.removeItem(at: journal(key))
        } catch {
            Self.log.error("couldn't note progress: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func forget(_ key: String) {
        transfers[key] = nil
        announced.remove(key)
        unsaved[key] = nil
        try? FileManager.default.removeItem(at: place(key))
    }

    private func load() {
        let places = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for place in places {
            guard let data = try? Data(contentsOf: place.appending(path: "state.json")),
                  var transfer = try? JSONDecoder().decode(PartialTransfer.self, from: data) else {
                try? FileManager.default.removeItem(at: place)
                continue
            }
            // The app was ended while it checked a file. Its last piece has to
            // come again, which starts the check again.
            for (itemKey, item) in transfer.items where !item.isComplete && item.received.count == item.size {
                transfer.items[itemKey]!.received.remove(max(0, item.size - FilePart.length)..<item.size)
                transfer.items[itemKey]!.arrivedSHA256Hex = nil
            }
            let key = Self.key(transfer.id, transfer.senderID)
            let arrived = (try? Data(contentsOf: journal(key)))?.split(separator: UInt8(ascii: "\n")) ?? []
            // A line that was cut short is of an item the sender wasn't told about.
            for item in arrived.compactMap({ try? JSONDecoder().decode(PartialTransfer.Item.self, from: $0) }) {
                transfer.items[item.info.itemKey] = item
            }
            transfers[key] = transfer
            if !arrived.isEmpty { save(key) }
        }
        removeExpired()
    }
}
