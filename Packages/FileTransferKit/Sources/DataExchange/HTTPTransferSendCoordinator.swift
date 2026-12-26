import CoreUtilities
import Domain
import Foundation
import OSLog

/// Per-batch state machine for the HTTP send path. Any number of batches run
/// side by side, to one device or several.
///
/// For each batch it computes checksums, starts uploads through the
/// `FileUploadGate` and applies `TransferRetryPolicy` to failed attempts
/// (re-resolving the peer's endpoint between attempts).
///
/// A file goes out whole at first, which is the least work and lets the system
/// carry on while the app is suspended. When that breaks off, the receiver is
/// asked which bytes it's missing, and only those follow, as `FilePart`s.
///
/// When the peer is gone, the batch pauses: it goes on when the peer connects
/// again or answers. With an `UnfinishedSendGate` it's on disk too, so it can
/// also go on after a restart (`unfinished(for:)`, `resume`).
///
/// If nothing gets through over HTTP at all while the peer is connected, the
/// batch's undelivered remainder goes over the connection, preserving the
/// transferID so the receiver sees one coherent incoming transfer.
/// `onItemCompleted` fires exactly once per file no matter which transport
/// carried it.
@MainActor
final class HTTPTransferSendCoordinator: HTTPTransferSending {
    nonisolated private static let log = Logger(subsystem: "com.qstrnd.FileTransfer", category: "HTTPTransfer")

    private let uploadGate: UploadTurns
    private let checksummer: any Checksumming
    private let retryPolicy: TransferRetryPolicy
    private let endpointResolver: any PeerEndpointResolving
    private weak var directFallback: (any DirectBatchSending)?
    private let activityGate: (any TransferActivityGate)?
    private let authorizer: any UploadAuthorizing
    /// Nil keeps sends in memory only.
    private let store: (any UnfinishedSendGate)?

    /// From this size on, a file is on its way before its checksum is known.
    /// Reading a smaller one first takes no time worth saving.
    private let lateChecksumFrom: Int64

    /// Pieces of a file on their way at once. In the background the system
    /// finishes what it was given, but the app may not get to give it more.
    private static let partsAtOnce = 3
    private static let partsAtOnceInBackground = 64
    private var isInBackground = false

    private var localIdentity: UUID?

    init(
        uploadGate: any FileUploadGate,
        endpointResolver: any PeerEndpointResolving,
        directFallback: any DirectBatchSending,
        checksummer: any Checksumming = StreamingSHA256Hasher(),
        retryPolicy: TransferRetryPolicy = TransferRetryPolicy(),
        activityGate: (any TransferActivityGate)? = nil,
        authorizer: any UploadAuthorizing = UploadTokenAuthorizer.shared,
        store: (any UnfinishedSendGate)? = nil,
        lateChecksumFrom: Int64 = 8 << 20,
        checkEvery: Duration = .seconds(2)
    ) {
        self.store = store
        self.lateChecksumFrom = lateChecksumFrom
        self.checkEvery = checkEvery
        self.authorizer = authorizer
        self.uploadGate = UploadTurns(uploadGate)
        self.endpointResolver = endpointResolver
        self.directFallback = directFallback
        self.checksummer = checksummer
        self.retryPolicy = retryPolicy
        self.activityGate = activityGate
        self.uploadGate.events = self
    }

    // MARK: - Batch state

    private enum ItemState {
        case preparing            // checksum in progress
        case asking(attempt: Int) // which bytes are missing
        case uploading(attempt: Int)
        case waitingRetry
        case paused               // until the peer is back
        case delivered
        case failed
        case handedToDirect
    }

    private final class Item {
        enum Source {
            case media(MediaFileToSend)
            case file(FileToSend)
        }

        let source: Source
        let itemKey: String
        let info: IncomingTransferItemInfo
        let progress: Progress
        let expectedBytes: Int64
        var state: ItemState = .preparing
        /// Where to read it: the batch's own copy once there is one.
        var fileURL: URL
        var sha256Hex: String?
        /// Reading the file for its checksum.
        var hashing: Task<Bool, Never>?
        var retryTask: Task<Void, Never>?
        var delivery = DeliveryProgress()

        // Pieces
        /// Bytes the receiver has for sure.
        var arrived: Int64 = 0
        /// The receiver got some of it at some point, so HTTP works between the two.
        var hasArrived = false
        /// Pieces still to be uploaded.
        var waiting: [Range<Int64>] = []
        /// Uploads running, by their key, and the bytes sent of each.
        var running: [String: (range: Range<Int64>, file: URL?, sent: Int64)] = [:]
        /// Being cut out of the file.
        var isCutting = false
        /// The receiver was asked whether it has the file by now.
        var isAsked = false

        init(source: Source, info: IncomingTransferItemInfo) {
            self.source = source
            self.itemKey = info.itemKey
            self.info = info
            self.fileURL = switch source {
            case .media(let file): file.url
            case .file(let file):  file.url
            }
            self.expectedBytes = HTTPTransferSendCoordinator.fileSize(fileURL)
            self.progress = Progress(totalUnitCount: max(1, expectedBytes))
        }

        var isDone: Bool {
            switch state {
            case .delivered, .failed: true
            default: false
            }
        }

        var isPaused: Bool { if case .paused = state { true } else { false } }

        /// Name of its copy in the batch's folder.
        var keptName: String { "\(info.index)_\(info.kind.rawValue).\(info.fileExtension)" }
    }

    private final class Batch {
        let transferID: String
        var peer: Peer
        var endpoint: PeerEndpoint
        /// The last one the peer gave out. The receiver takes it for this batch
        /// also after that connection.
        var pass: UploadPass?
        var items: [String: Item] = [:]
        /// Nil for a batch of an earlier launch nobody has resumed yet.
        var onItemCompleted: (@MainActor (Result<Void, TransferSendError>) -> Void)?
        var fellBackToDirect = false
        var directMirrorTask: Task<Void, Never>?
        /// The direct transfer carrying each item handed to the connection, by item key, so
        /// cancelling the item can cancel the transfer that carries it.
        var directProgressByItemKey: [String: Progress] = [:]
        /// Looks for the peer while the batch is paused.
        var searchTask: Task<Void, Never>?
        /// Either side disconnected on purpose: wait for a new connection.
        var isOnHold = false
        /// Checks in a row during which nothing moved.
        var quietChecks = 0
        var isSaveDue = false

        init(transferID: String, peer: Peer, endpoint: PeerEndpoint) {
            self.transferID = transferID
            self.peer = peer
            self.endpoint = endpoint
        }

        /// Something is going on, or will by itself.
        var isActive: Bool { onItemCompleted != nil && items.values.contains { !$0.isDone && !$0.isPaused } }
    }

    private var batches: [String: Batch] = [:]          // by transferID
    private var batchByItemKey: [String: String] = [:]  // itemKey → transferID

    // MARK: - HTTPTransferSending

    func setLocalIdentity(deviceID: UUID) {
        localIdentity = deviceID
        restore()
    }

    var isIdle: Bool { !batches.values.contains(where: \.isActive) }
    var hasPausedSends: Bool {
        batches.values.contains { $0.onItemCompleted != nil && $0.items.values.contains(where: \.isPaused) }
    }
    private var wasIdle = true

    private func activityMayHaveChanged() {
        if isIdle, !wasIdle { onIdle?() }
        wasIdle = isIdle
    }

    var onIdle: (@MainActor () -> Void)?
    var onWake: (@MainActor () -> Void)?

    func sendMedia(
        _ files: [MediaFileToSend], to peer: Peer, endpoint: PeerEndpoint,
        onItemCompleted: @escaping @MainActor (Result<Void, TransferSendError>) -> Void
    ) -> [Progress] {
        let transferID = Self.newTransferID()
        let items = files.map { file in
            let ext = file.url.pathExtension.isEmpty
                ? (file.kind == .livePhotoVideo ? "mov" : "jpg")
                : file.url.pathExtension.lowercased()
            let info = IncomingTransferItemInfo(
                transferID: transferID, index: file.logicalIndex, total: file.logicalTotal,
                payload: .media, kind: file.kind,
                fileName: file.suggestedName, fileExtension: ext
            )
            return Item(source: .media(file), info: info)
        }
        return startBatch(transferID: transferID, items: items, peer: peer,
                          endpoint: endpoint, onItemCompleted: onItemCompleted)
    }

    func sendFiles(
        _ files: [FileToSend], to peer: Peer, endpoint: PeerEndpoint,
        onItemCompleted: @escaping @MainActor (Result<Void, TransferSendError>) -> Void
    ) -> [Progress] {
        let transferID = Self.newTransferID()
        let items = files.map { file in
            let ext = file.url.pathExtension.isEmpty ? "bin" : file.url.pathExtension.lowercased()
            let info = IncomingTransferItemInfo(
                transferID: transferID, index: file.index, total: file.total,
                payload: .file, kind: .regular,
                fileName: file.name, fileExtension: ext
            )
            return Item(source: .file(file), info: info)
        }
        return startBatch(transferID: transferID, items: items, peer: peer,
                          endpoint: endpoint, onItemCompleted: onItemCompleted)
    }

    // MARK: - Batch lifecycle

    private func startBatch(
        transferID: String, items: [Item], peer: Peer, endpoint: PeerEndpoint,
        onItemCompleted: @escaping @MainActor (Result<Void, TransferSendError>) -> Void
    ) -> [Progress] {
        let batch = Batch(transferID: transferID, peer: peer, endpoint: endpoint)
        batch.onItemCompleted = onItemCompleted
        add(items, to: batch)
        save(batch)
        Self.log.info("batch \(transferID, privacy: .public) → \(peer.displayName, privacy: .private(mask: .hash)): \(items.count) item(s) via HTTP")
        startActivity(for: batch)
        prepare(items)
        activityMayHaveChanged()
        watchForStandstill()
        return items.map(\.progress)
    }

    private func add(_ items: [Item], to batch: Batch) {
        for item in items {
            batch.items[item.itemKey] = item
            batchByItemKey[item.itemKey] = batch.transferID
            // Cancelling the Progress the sender holds stops this item.
            let itemKey = item.itemKey
            item.progress.cancellationHandler = { [weak self] in
                Task { @MainActor in self?.cancelItem(itemKey: itemKey) }
            }
        }
        batches[batch.transferID] = batch
    }

    /// Files read at once to compute their checksums. More would only make
    /// the first one wait.
    private static let preparationsAtOnce = 4

    /// In order, so the first file is on its way while the rest is still read.
    private func prepare(_ items: [Item]) {
        var waiting = items[...]
        func next() {
            guard let item = waiting.popFirst() else { return }
            Task { [weak self] in
                await self?.prepareAndUpload(itemKey: item.itemKey)
                next()
            }
        }
        for _ in 0..<Self.preparationsAtOnce { next() }
    }

    private func startActivity(for batch: Batch) {
        activityGate?.startActivity(
            key: batch.transferID, peerName: batch.peer.displayName,
            direction: .send, totalItems: batch.items.count
        )
    }

    var bytesOnTheWay: (sent: Int64, total: Int64) {
        batches.values.filter(\.isActive).flatMap(\.items.values).reduce((0, 0)) {
            ($0.0 + $1.progress.completedUnitCount, $0.1 + $1.progress.totalUnitCount)
        }
    }

    /// Aggregated batch progress for the Live Activity: byte fraction across
    /// all items + count of terminally-delivered items.
    private func notifyActivityProgress(_ batch: Batch) {
        guard activityGate != nil else { return }
        let items = batch.items.values
        let totalBytes = items.reduce(Int64(0)) { $0 + $1.progress.totalUnitCount }
        let sentBytes = items.reduce(Int64(0)) { $0 + $1.progress.completedUnitCount }
        let delivered = items.count { if case .delivered = $0.state { true } else { false } }
        let progress = totalBytes > 0 ? Double(sentBytes) / Double(totalBytes) : 0
        activityGate?.updateActivity(key: batch.transferID, progress: progress, completedItems: delivered)
    }

    private func prepareAndUpload(itemKey: String) async {
        guard let (batch, item) = lookup(itemKey), case .preparing = item.state else { return }
        // The original is a temporary file, and the system may delete it
        // before the peer is back. Without a copy the send isn't kept.
        if let store, batch.peer.deviceID != nil, item.fileURL.lastPathComponent != item.keptName,
           let copy = try? await store.keep(item.fileURL, as: item.keptName, for: batch.transferID) {
            guard batches[batch.transferID] != nil else {
                if !cancelledSends.contains(where: { $0.id == batch.transferID }) { store.remove(batch.transferID) }
                return
            }
            item.fileURL = copy
        }
        guard case .preparing = item.state else { return }
        if canChecksumLater(item, in: batch) {
            uploadWhole(item, in: batch, attempt: 1)
            guard await checksum(item, in: batch) else { return }
            // Usually long before the last byte is there, so the peer can
            // check the file and hand it over the moment it's complete, even
            // when this app is suspended by then.
            tellChecksum(of: item, in: batch)
        } else {
            guard await checksum(item, in: batch), case .preparing = item.state else { return }
            uploadWhole(item, in: batch, attempt: 1)
        }
    }

    private func canChecksumLater(_ item: Item, in batch: Batch) -> Bool {
        item.sha256Hex == nil && store != nil && item.expectedBytes >= lateChecksumFrom
            && (livePass(of: batch) ?? batch.pass)?.takesLateChecksum == true
    }

    /// Computes it once per item; the file doesn't change while it's sent.
    /// Settles the item and returns false when the file is gone.
    private func checksum(_ item: Item, in batch: Batch) async -> Bool {
        if item.sha256Hex != nil { return true }
        let hashing = item.hashing ?? Task {
            do {
                item.sha256Hex = try await checksummer.sha256Hex(of: item.fileURL)
                saveSoon(batch)
                return true
            } catch {
                Self.log.error("checksum failed for \(item.itemKey, privacy: .public): \(error.localizedDescription, privacy: .public)")
                stopUploads(of: item)
                complete(item, in: batch, with: .failure(.sourceFileMissing))
                return false
            }
        }
        item.hashing = hashing
        defer { item.hashing = nil }
        return await hashing.value
    }

    private func tellChecksum(of item: Item, in batch: Batch) {
        guard case .uploading = item.state, !item.running.isEmpty else { return }
        askWhetherItArrived(item, in: batch)
    }

    /// What every request about the item says. Nil when it can't be sent.
    private func request(
        for item: Item, in batch: Batch, key: String, file: URL, bytes: Int64, extra: [String: String] = [:]
    ) -> FileUploadRequest? {
        guard let localIdentity else {
            Self.log.error("no local identity — cannot build upload headers")
            return nil
        }
        guard let pass = livePass(of: batch) ?? batch.pass else { return nil }
        batch.pass = pass
        var headers = TransferHTTPHeaders.encode(item: item.info, senderID: localIdentity, sha256Hex: item.sha256Hex)
        headers[TransferHTTPHeaders.auth] = pass.token
        if store != nil { headers[TransferHTTPHeaders.resumes] = "1" }
        headers.merge(extra) { $1 }
        return FileUploadRequest(
            endpoint: batch.endpoint, serverKey: pass.serverKey, fileURL: file,
            headers: headers, itemKey: key, expectedBytes: bytes)
    }

    /// There while the peer is connected.
    private func livePass(of batch: Batch) -> UploadPass? {
        batch.peer.deviceID.flatMap(authorizer.outboundPass(for:))
    }

    private func uploadWhole(_ item: Item, in batch: Batch, attempt: Int) {
        guard !batch.fellBackToDirect else { return }
        item.state = .uploading(attempt: attempt)
        item.arrived = 0
        item.waiting = []
        item.progress.completedUnitCount = 0
        item.delivery = DeliveryProgress()
        // Missing only if the connection ended before the batch began.
        guard let request = request(for: item, in: batch, key: item.itemKey, file: item.fileURL, bytes: item.expectedBytes) else {
            handleFailedAttempt(item, in: batch, outcome: .rejected(status: 403), attempt: attempt)
            return
        }
        item.running = [item.itemKey: (0..<item.expectedBytes, nil, 0)]
        uploadGate.upload(request)
    }

    // MARK: - Pieces

    /// Asks the peer what it needs of the item, and sends that.
    private func askAndUpload(_ item: Item, in batch: Batch, attempt: Int) {
        guard !batch.fellBackToDirect, !item.isDone else { return }
        guard item.sha256Hex != nil else {
            item.state = .preparing
            Task { [weak self] in
                guard let self, await checksum(item, in: batch), case .preparing = item.state else { return }
                askAndUpload(item, in: batch, attempt: attempt)
            }
            return
        }
        // Pieces need a place to be cut to.
        guard store != nil else { return uploadWhole(item, in: batch, attempt: attempt) }
        item.state = .asking(attempt: attempt)
        Task { [weak self] in
            guard let self else { return }
            var answer = MissingBytesAnswer.failed(.rejected(status: 403))
            if let request = request(for: item, in: batch, key: item.itemKey, file: item.fileURL, bytes: item.expectedBytes) {
                answer = await uploadGate.missingBytes(of: request)
            }
            guard case .asking(attempt) = item.state else { return }
            batch.quietChecks = 0
            switch answer {
            case .complete:
                item.progress.completedUnitCount = item.progress.totalUnitCount
                complete(item, in: batch, with: .success(()))
            case .unsupported:
                uploadWhole(item, in: batch, attempt: attempt)
            case .missing(let ranges):
                let arrived = item.expectedBytes - ranges.count
                // Getting further is what counts, not how often it broke off.
                let attempt = arrived > item.arrived ? 1 : attempt
                guard arrived > 0 else { return uploadWhole(item, in: batch, attempt: attempt) }
                Self.log.info("\(item.itemKey, privacy: .public): going on with \(arrived) of \(item.expectedBytes) bytes there")
                item.state = .uploading(attempt: attempt)
                item.arrived = arrived
                item.hasArrived = true
                item.waiting = ranges.pieces(of: FilePart.length)
                item.progress.completedUnitCount = arrived
                item.delivery = DeliveryProgress()
                uploadNextParts(of: item, in: batch)
            case .failed(let outcome):
                handleFailedAttempt(item, in: batch, outcome: outcome, attempt: attempt)
            }
        }
    }

    /// Keeps a few pieces on their way.
    private func uploadNextParts(of item: Item, in batch: Batch) {
        guard case .uploading(let attempt) = item.state, !item.isCutting, let store else { return }
        guard !item.waiting.isEmpty else {
            // The peer has the last word on whether it's all there.
            if item.running.isEmpty { askAndUpload(item, in: batch, attempt: attempt + 1) }
            return
        }
        guard item.running.count < (isInBackground ? Self.partsAtOnceInBackground : Self.partsAtOnce) else { return }
        let range = item.waiting.removeFirst()
        item.isCutting = true
        Task { [weak self] in
            let part = try? await store.cut(range, of: item.fileURL, for: batch.transferID)
            item.isCutting = false
            guard let self, case .uploading = item.state else {
                if let part { try? FileManager.default.removeItem(at: part.url) }
                return
            }
            let key = "\(item.itemKey)@\(range.lowerBound)"
            guard let part, let request = request(
                for: item, in: batch, key: key, file: part.url, bytes: Int64(range.count),
                extra: [
                    TransferHTTPHeaders.part: FilePart(range: range, size: item.expectedBytes, sha256Hex: part.sha256Hex).text,
                    TransferHTTPHeaders.partSHA256: part.sha256Hex,
                ]) else {
                // No room for the piece, most likely. The ones on their way make some.
                item.waiting.insert(range, at: 0)
                if item.running.isEmpty {
                    let isGone = !FileManager.default.isReadableFile(atPath: item.fileURL.path)
                    if isGone { complete(item, in: batch, with: .failure(.sourceFileMissing)) }
                    else { handleFailedAttempt(item, in: batch, outcome: .transport("couldn't cut a piece"), attempt: attempt) }
                }
                return
            }
            item.running[key] = (range, part.url, 0)
            uploadGate.upload(request)
            uploadNextParts(of: item, in: batch)
        }
    }

    /// Stops the item's uploads. What arrived of them stays at the peer.
    private func stopUploads(of item: Item) {
        item.waiting = []
        guard !item.running.isEmpty else { return }
        let files = item.running.values.compactMap(\.file)
        item.running = [:]
        uploadGate.cancelUploads(withPrefix: item.itemKey)
        for file in files { try? FileManager.default.removeItem(at: file) }
    }

    func setInBackground(_ isInBackground: Bool) {
        self.isInBackground = isInBackground
        uploadGate.handsOverAll = isInBackground
        guard isInBackground else { return }
        for batch in batches.values where batch.isActive {
            for item in batch.items.values { uploadNextParts(of: item, in: batch) }
        }
    }

    // MARK: - Pausing

    /// Waits for the peer. Everything that arrived stays there.
    private func pause(_ item: Item, in batch: Batch) {
        Self.log.info("pausing \(item.itemKey, privacy: .public)")
        item.retryTask?.cancel()
        item.retryTask = nil
        stopUploads(of: item)
        item.state = .paused
        item.progress.pause()
        save(batch)
        if !batch.isActive { activityGate?.endActivity(key: batch.transferID, outcome: .failure) }
        activityMayHaveChanged()
        searchForPeer(of: batch)
    }

    private static let searchEvery: Duration = .seconds(10)

    /// The peer may be back at its server without a connection to it.
    private func searchForPeer(of batch: Batch) {
        guard batch.searchTask == nil, !batch.isOnHold, batch.onItemCompleted != nil else { return }
        batch.searchTask = Task { [weak self] in
            defer { batch.searchTask = nil }
            while true {
                try? await Task.sleep(for: Self.searchEvery)
                guard !Task.isCancelled, let self, !batch.isOnHold,
                      let item = batch.items.values.first(where: \.isPaused) else { return }
                await refreshEndpoint(of: batch)
                guard await checksum(item, in: batch), let request = request(
                    for: item, in: batch, key: item.itemKey, file: item.fileURL, bytes: item.expectedBytes) else { return }
                switch await uploadGate.missingBytes(of: request) {
                case .failed(.rejected(status: 403)):
                    return // It wants a new connection first.
                case .failed:
                    continue
                case .complete, .missing, .unsupported:
                    guard !Task.isCancelled, !batch.isOnHold else { return }
                    return goOn(batch)
                }
            }
        }
    }

    private func goOn(_ batch: Batch) {
        let paused = batch.items.values.filter(\.isPaused)
        guard !paused.isEmpty, batch.onItemCompleted != nil else { return }
        Self.log.info("batch \(batch.transferID, privacy: .public) goes on with \(paused.count) item(s)")
        startActivity(for: batch)
        for item in paused {
            item.progress.resume()
            askAndUpload(item, in: batch, attempt: 1)
        }
        activityMayHaveChanged()
        watchForStandstill()
    }

    func peerReady(_ peer: Peer) {
        guard let id = peer.deviceID else { return }
        // Cancelled while it was away: it can delete what it has.
        for send in cancelledSends where send.peerID == id {
            directFallback?.abandonTransfer(send.id, to: peer)
            store?.remove(send.id)
        }
        cancelledSends.removeAll { $0.peerID == id }
        for batch in batches.values where batch.peer.deviceID == id {
            batch.peer = peer
            batch.isOnHold = false
            batch.pass = livePass(of: batch) ?? batch.pass
            batch.endpoint = endpointResolver.cachedEndpoint(for: id) ?? batch.endpoint
            batch.searchTask?.cancel()
            goOn(batch)
        }
    }

    func hold(_ peer: Peer) {
        for batch in batches.values where batch.peer == peer && !batch.fellBackToDirect {
            batch.isOnHold = true
            batch.searchTask?.cancel()
            for item in batch.items.values where !item.isDone && !item.isPaused { pause(item, in: batch) }
        }
    }

    private var isWatching = false
    private let checkEvery: Duration
    /// A minute. Counted in checks, not on the clock: time the app was suspended
    /// says nothing about the upload.
    private static let quietChecksAllowed = 30
    /// When the connection to the peer is over as well, it's most likely gone.
    /// In the background that connection ends anyway, while uploads go on.
    private static let quietChecksAllowedAlone = 4

    /// The system keeps trying an upload that stands still without telling, so
    /// this looks for itself.
    private func watchForStandstill() {
        guard !isWatching else { return }
        isWatching = true
        Task { [weak self] in
            while let self, !self.isIdle {
                try? await Task.sleep(for: self.checkEvery)
                for batch in self.batches.values where batch.isActive && !batch.fellBackToDirect { self.checkForStandstill(batch) }
            }
            self?.isWatching = false
        }
    }

    private static let questionsAtOnce = 8

    private func checkForStandstill(_ batch: Batch) {
        batch.quietChecks += 1
        // Of a thousand files most are still waiting for their turn, and asking
        // for each would keep the peer busy. When nothing moves, any may be it.
        let isQuiet = batch.quietChecks > 1
        batch.items.values
            .filter { isQuiet || $0.running.values.contains { $0.sent >= $0.range.count } }
            .prefix(Self.questionsAtOnce)
            .forEach { askWhetherItArrived($0, in: batch) }
        let isAlone = store != nil && livePass(of: batch) == nil && !isInBackground
        guard batch.quietChecks > (isAlone ? Self.quietChecksAllowedAlone : Self.quietChecksAllowed) else { return }
        batch.quietChecks = 0
        for item in batch.items.values {
            guard case .uploading(let attempt) = item.state, !item.running.isEmpty else { continue }
            guard !isAlone else {
                pause(item, in: batch)
                continue
            }
            Self.log.warning("\(item.itemKey, privacy: .public) stands still — starting over from where it is")
            handleFailedAttempt(item, in: batch, outcome: .transport("stands still"), attempt: attempt)
        }
    }

    /// The answer to an upload can get lost on the way, and then nothing tells
    /// that the file is there: the upload would look unfinished for a minute.
    private func askWhetherItArrived(_ item: Item, in batch: Batch) {
        guard case .uploading = item.state, !item.running.isEmpty, !item.isAsked, item.sha256Hex != nil, let request = request(
            for: item, in: batch, key: item.itemKey, file: item.fileURL, bytes: item.expectedBytes) else { return }
        item.isAsked = true
        Task { [weak self] in
            let answer = await self?.uploadGate.missingBytes(of: request)
            item.isAsked = false
            guard let self, !batch.fellBackToDirect, case .uploading = item.state else { return }
            switch answer {
            case .complete:
                Self.log.info("\(item.itemKey, privacy: .public) is there, though no answer came")
                stopUploads(of: item)
                item.progress.completedUnitCount = item.progress.totalUnitCount
                complete(item, in: batch, with: .success(()))
            case .missing(let missing):
                // The same for pieces: those that aren't missing have arrived.
                let there = item.running.filter { key, upload in
                    key != item.itemKey && !missing.ranges.contains { $0.overlaps(upload.range) }
                }
                for key in there.keys { uploadFinished(itemKey: key, outcome: .delivered) }
            case .unsupported, .failed, nil:
                break
            }
        }
    }

    // MARK: - After a restart

    /// Cancelled while the peer was away.
    private var cancelledSends: [UnfinishedSend] = []
    private var isRestored = false

    /// For steps that cost little to repeat: the peer knows what it has. A
    /// batch of a thousand files would otherwise be written down twice as often.
    private func saveSoon(_ batch: Batch) {
        guard store != nil, !batch.isSaveDue else { return }
        batch.isSaveDue = true
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            if batch.isSaveDue { self?.save(batch) }
        }
    }

    private func save(_ batch: Batch) {
        batch.isSaveDue = false
        guard let store, let peerID = batch.peer.deviceID, batches[batch.transferID] != nil else { return }
        store.save(UnfinishedSend(
            id: batch.transferID, peerID: peerID, peerName: batch.peer.displayName,
            items: batch.items.values.map { item in
                let isDelivered = if case .delivered = item.state { true } else { false }
                return UnfinishedSend.Item(
                    info: item.info, file: item.keptName, size: item.expectedBytes,
                    sha256Hex: item.sha256Hex, isDelivered: isDelivered)
            },
            endpoint: batch.endpoint, pass: livePass(of: batch) ?? batch.pass, lastChange: .now))
    }

    /// Takes up the unfinished sends of earlier launches, paused.
    private func restore() {
        guard let store, !isRestored else { return }
        isRestored = true
        for send in store.all() {
            if send.isCancelled { cancelledSends.append(send); continue }
            let batch = Batch(
                transferID: send.id, peer: Peer(displayName: send.peerName, deviceID: send.peerID), endpoint: send.endpoint)
            batch.pass = send.pass
            let items = send.items.map { kept in
                let url = store.url(of: kept, in: send.id)
                let source: Item.Source = switch kept.info.payload {
                case .media: .media(MediaFileToSend(
                    url: url, logicalIndex: kept.info.index, logicalTotal: kept.info.total,
                    kind: kept.info.kind, suggestedName: kept.info.fileName))
                case .file: .file(FileToSend(url: url, name: kept.info.fileName ?? kept.file, index: kept.info.index, total: kept.info.total))
                }
                let item = Item(source: source, info: kept.info)
                item.sha256Hex = kept.sha256Hex
                item.state = kept.isDelivered ? .delivered : .paused
                return item
            }
            // Its copies weren't made in time.
            guard items.contains(where: \.isPaused),
                  items.allSatisfy({ $0.isDone || FileManager.default.fileExists(atPath: $0.fileURL.path) }) else {
                store.remove(send.id)
                continue
            }
            add(items, to: batch)
        }
    }

    func unfinished(for peer: Peer) -> [String] {
        batches.values.filter { $0.onItemCompleted == nil && $0.peer.deviceID == peer.deviceID }.map(\.transferID).sorted()
    }

    func resume(
        _ transferID: String, onItemCompleted: @escaping @MainActor (Result<Void, TransferSendError>) -> Void
    ) -> [Progress] {
        guard let batch = batches[transferID], batch.onItemCompleted == nil else { return [] }
        batch.onItemCompleted = onItemCompleted
        // The system may still be at it from back then.
        uploadGate.cancelUploads(withPrefix: transferID)
        let items = batch.items.values.filter { !$0.isDone }
        goOn(batch)
        return items.map(\.progress)
    }

    // MARK: - Cancellation

    private func cancelItem(itemKey: String) {
        guard let (batch, item) = lookup(itemKey) else { return }
        Self.log.info("cancelling \(itemKey, privacy: .public)")
        switch item.state {
        case .delivered, .failed:
            return
        case .handedToDirect:
            // The direct transfer reports the cancellation through its own
            // completion, which settles one handed-over item.
            batch.directProgressByItemKey[itemKey]?.cancel()
        case .preparing, .asking, .waitingRetry, .uploading, .paused:
            item.retryTask?.cancel()
            item.retryTask = nil
            let files = item.running.values.compactMap(\.file)
            item.running = [:]
            item.waiting = []
            for file in files { try? FileManager.default.removeItem(at: file) }
            // Settle first: the upload's own .cancelled outcome then finds no
            // item to retry.
            complete(item, in: batch, with: .failure(.cancelled))
            uploadGate.cancelUploads(withPrefix: itemKey)
        }
    }

    // MARK: - Retry / fallback / completion

    private func handleFailedAttempt(_ item: Item, in batch: Batch, outcome: FileUploadOutcome, attempt: Int) {
        Self.log.info("\(item.itemKey, privacy: .public) attempt \(attempt) ended: \(String(describing: outcome), privacy: .public)")
        stopUploads(of: item)
        // Most likely the app is about to end. Everything is kept for next time.
        if outcome == .cancelled, store != nil, livePass(of: batch) == nil { return pause(item, in: batch) }
        switch retryPolicy.decision(outcome: outcome, attempt: attempt) {
        case .retry(let delay):
            retry(item, in: batch, after: delay, attempt: attempt + 1)
        case .fallbackToDirect:
            if store != nil, livePass(of: batch) == nil {
                pause(item, in: batch)
            } else if store != nil, item.hasArrived, outcome != .rejected(status: 422) {
                // HTTP worked until now, so the peer is likely gone and the
                // connection hasn't noticed yet. It would have to start the
                // file over, too.
                retry(item, in: batch, after: retryPolicy.maxDelay, attempt: 1)
            } else {
                fallBackToDirect(batch, trigger: outcome)
            }
        case .fail:
            complete(item, in: batch, with: .failure(Self.sendError(from: outcome)))
        }
    }

    private func retry(_ item: Item, in batch: Batch, after delay: Duration, attempt: Int) {
        Self.log.info("retrying \(item.itemKey, privacy: .public) (attempt \(attempt)) in \(delay.components.seconds)s")
        item.state = .waitingRetry
        item.retryTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            await refreshEndpoint(of: batch)
            guard !Task.isCancelled, !batch.fellBackToDirect, case .waitingRetry = item.state else { return }
            askAndUpload(item, in: batch, attempt: attempt)
        }
    }

    /// The endpoint may have gone stale (listener restarted on a new port);
    /// re-resolve so IP/port changes heal mid-batch.
    private func refreshEndpoint(of batch: Batch) async {
        guard let deviceID = batch.peer.deviceID else { return }
        endpointResolver.invalidate(deviceID: deviceID)
        if let fresh = await endpointResolver.resolveEndpoint(for: deviceID) { batch.endpoint = fresh }
    }

    private func fallBackToDirect(_ batch: Batch, trigger: FileUploadOutcome) {
        guard !batch.fellBackToDirect else { return }
        batch.fellBackToDirect = true

        // Stop everything still in flight or scheduled for this batch.
        for item in batch.items.values {
            item.retryTask?.cancel()
            item.retryTask = nil
            item.running = [:]
            item.waiting = []
        }
        uploadGate.cancelUploads(withPrefix: batch.transferID)

        let undelivered = batch.items.values.filter { item in
            switch item.state {
            case .delivered, .failed: false
            default: true
            }
        }
        guard !undelivered.isEmpty else { return }
        for item in undelivered { item.state = .handedToDirect }

        Self.log.warning("batch \(batch.transferID, privacy: .public): HTTP exhausted (\(String(describing: trigger), privacy: .public)) — falling back to the connection for \(undelivered.count) item(s)")

        let mediaFiles = undelivered.compactMap { if case .media(let f) = $0.source { f } else { nil } }
        let regularFiles = undelivered.compactMap { if case .file(let f) = $0.source { f } else { nil } }

        // Bridge each per-item terminal outcome straight through to the
        // batch's completion closure — identity doesn't matter to the UI,
        // only that the total count of terminal outcomes is exact.
        var directProgresses: [Progress] = []
        let onDirectItemCompleted: @MainActor (Result<Void, TransferSendError>) -> Void = { [weak self] result in
            guard let self, let batch = batches[batch.transferID] else { return }
            settleOneDirectItem(in: batch, result: result)
        }

        if let directFallback {
            if !mediaFiles.isEmpty {
                directProgresses += directFallback.sendMedia(mediaFiles, to: batch.peer,
                                                       transferID: batch.transferID,
                                                       onItemCompleted: onDirectItemCompleted)
            }
            if !regularFiles.isEmpty {
                directProgresses += directFallback.sendFiles(regularFiles, to: batch.peer,
                                                       transferID: batch.transferID,
                                                       onItemCompleted: onDirectItemCompleted)
            }
        }

        guard !directProgresses.isEmpty else {
            if store != nil {
                // It's gone, and only just: it may come back.
                batch.fellBackToDirect = false
                for item in undelivered { pause(item, in: batch) }
                return
            }
            // The connection is also unavailable (no session / peer gone) — the honest end.
            Self.log.error("batch \(batch.transferID, privacy: .public): direct fallback unavailable — failing \(undelivered.count) item(s)")
            for item in undelivered {
                complete(item, in: batch, with: .failure(.peerUnreachable))
            }
            return
        }

        for (source, item) in zip(directProgresses, undelivered) {
            batch.directProgressByItemKey[item.itemKey] = source
        }
        mirrorDirectProgress(directProgresses, onto: undelivered.map(\.progress), in: batch)
    }

    /// Marks one still-handed-over item terminal and forwards the outcome.
    private func settleOneDirectItem(in batch: Batch, result: Result<Void, TransferSendError>) {
        guard let item = batch.items.values.first(where: {
            if case .handedToDirect = $0.state { true } else { false }
        }) else { return }
        if case .success = result {
            item.progress.completedUnitCount = item.progress.totalUnitCount
        }
        complete(item, in: batch, with: result)
    }

    /// Mirrors direct transfer progress onto the original per-item Progress
    /// objects (the ones the send UI is polling) for the fallback's duration.
    private func mirrorDirectProgress(_ sources: [Progress], onto targets: [Progress], in batch: Batch) {
        batch.directMirrorTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard let self, let batch = batches[batch.transferID] else { return }
                let stillRunning = batch.items.values.contains {
                    if case .handedToDirect = $0.state { true } else { false }
                }
                guard stillRunning else { return }
                for (source, target) in zip(sources, targets)
                where target.completedUnitCount < target.totalUnitCount {
                    target.completedUnitCount =
                        Int64(source.fractionCompleted * Double(target.totalUnitCount))
                }
                notifyActivityProgress(batch)
            }
        }
    }

    private func complete(_ item: Item, in batch: Batch, with result: Result<Void, TransferSendError>) {
        switch item.state {
        case .delivered, .failed: return // already terminal
        default: break
        }
        item.state = if case .success = result { .delivered } else { .failed }
        batchByItemKey[item.itemKey] = nil
        batch.onItemCompleted?(result)
        batch.quietChecks = 0

        let allDone = batch.items.values.allSatisfy {
            switch $0.state {
            case .delivered, .failed: true
            default: false
            }
        }
        if allDone {
            Self.log.info("batch \(batch.transferID, privacy: .public) finished")
            batch.directMirrorTask?.cancel()
            batch.searchTask?.cancel()
            let anyFailed = batch.items.values.contains {
                if case .failed = $0.state { true } else { false }
            }
            activityGate?.endActivity(key: batch.transferID, outcome: anyFailed ? .failure : .success)
            // The receiver only accepts whole batches; tell it this one won't be.
            if anyFailed { giveUp(batch) }
            batches[batch.transferID] = nil
            if !cancelledSends.contains(where: { $0.id == batch.transferID }) { store?.remove(batch.transferID) }
            activityMayHaveChanged()
        } else {
            saveSoon(batch)
            notifyActivityProgress(batch)
            activityMayHaveChanged()
        }
    }

    /// Tells the peer to drop the batch, now or when it's back.
    private func giveUp(_ batch: Batch) {
        guard let store, let peerID = batch.peer.deviceID, livePass(of: batch) == nil else {
            directFallback?.abandonTransfer(batch.transferID, to: batch.peer)
            return
        }
        let send = UnfinishedSend(
            id: batch.transferID, peerID: peerID, peerName: batch.peer.displayName, items: [],
            endpoint: batch.endpoint, isCancelled: true, lastChange: .now)
        cancelledSends.append(send)
        store.remove(send.id)
        store.save(send)
    }

    // MARK: - Helpers

    /// - Parameter key: an item's, or that of one of its pieces.
    private func lookup(_ key: String) -> (Batch, Item)? {
        let itemKey = String(key.prefix { $0 != "@" })
        guard let transferID = batchByItemKey[itemKey],
              let batch = batches[transferID],
              let item = batch.items[itemKey] else { return nil }
        return (batch, item)
    }

    nonisolated private static func sendError(from outcome: FileUploadOutcome) -> TransferSendError {
        switch outcome {
        case .delivered, .awaitingChecksum: .peerUnreachable // unreachable in practice
        case .cancelled:               .cancelled
        case .rejected(let status):    .serverRejected(status: status)
        case .transport(let message):  .connectionFailed(message)
        }
    }

    nonisolated private static func newTransferID() -> String {
        UUID().uuidString.replacingOccurrences(of: "-", with: "")
    }

    nonisolated fileprivate static func fileSize(_ url: URL) -> Int64 {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64).flatMap { $0 } ?? 0
    }
}

// MARK: - FileUploadEvents

extension HTTPTransferSendCoordinator: FileUploadEvents {

    func uploadProgressed(itemKey: String, sentBytes: Int64, totalBytes: Int64) {
        guard let (batch, item) = lookup(itemKey), !batch.fellBackToDirect,
              case .uploading = item.state, item.running[itemKey] != nil else { return }
        item.running[itemKey]!.sent = sentBytes
        batch.quietChecks = 0
        let sent = item.arrived + item.running.values.reduce(0) { $0 + $1.sent }
        guard let shown = item.delivery.sent(min(sent, item.progress.totalUnitCount)) else { return }
        item.progress.completedUnitCount = shown
        notifyActivityProgress(batch)
    }

    func peerReceived(_ bytes: Int64, ofItem itemKey: String, from peer: Peer) {
        guard let (batch, item) = lookup(itemKey), batch.peer == peer, !batch.fellBackToDirect,
              case .uploading = item.state else { return }
        batch.quietChecks = 0
        item.hasArrived = item.hasArrived || bytes > 0
        item.progress.completedUnitCount = item.delivery.received(bytes, of: item.progress.totalUnitCount)
        notifyActivityProgress(batch)
    }

    func uploadFinished(itemKey: String, outcome: FileUploadOutcome) {
        guard let (batch, item) = lookup(itemKey) else { return }
        // Outcomes for items already handed to the connection (their HTTP task was
        // cancelled) or otherwise settled must not re-enter the state machine.
        // The same goes for uploads that were stopped, except that one of an
        // earlier launch may have made it.
        guard case .uploading(let attempt) = item.state, let upload = item.running.removeValue(forKey: itemKey) else {
            if outcome == .delivered, itemKey == item.itemKey, item.isPaused, batch.onItemCompleted == nil {
                item.state = .delivered
                save(batch)
            }
            return
        }
        batch.quietChecks = 0
        if let file = upload.file { try? FileManager.default.removeItem(at: file) }

        switch outcome {
        case .delivered where itemKey != item.itemKey:
            item.arrived += Int64(upload.range.count)
            uploadNextParts(of: item, in: batch)
        case .awaitingChecksum, .rejected(status: 416):
            // All there but the checksum, or a part of it from before.
            askAndUpload(item, in: batch, attempt: attempt + 1)
        case .delivered:
            item.progress.completedUnitCount = item.progress.totalUnitCount
            complete(item, in: batch, with: .success(()))
        case .cancelled where batch.fellBackToDirect:
            break // expected: we cancelled it ourselves during fallback
        default:
            handleFailedAttempt(item, in: batch, outcome: outcome, attempt: attempt)
        }
    }

    func wokenForUploads() { onWake?() }
}
