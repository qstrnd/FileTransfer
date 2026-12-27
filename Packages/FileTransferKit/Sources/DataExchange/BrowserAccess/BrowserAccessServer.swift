import CoreNetworking
import CoreSystem
import CoreUtilities
import Domain
import Foundation
import Network
import Observation
import OSLog
import UIKit
import UniformTypeIdentifiers

/// Serves the web page and keeps track of the people on it.
///
/// Who gets in: only someone with the link's token (from the QR code) or the
/// 4-digit code. Either is exchanged for a session cookie, which every other
/// request needs. Requests must also name this device's own address, so a
/// website elsewhere can't reach the page through the visitor's browser.
///
/// The connection isn't encrypted: browsers offer no way to trust a
/// certificate for a local address without a warning. Encrypting inside the
/// page wouldn't help either: its script arrives over the same connection, so
/// whoever can change that connection can change the script.
@MainActor
@Observable
public final class BrowserAccessServer: BrowserAccessGate {
    nonisolated private static let log = Logger(subsystem: "com.qstrnd.FileTransfer", category: "BrowserAccess")
    nonisolated static let cookieName = "ft_session"
    /// Tried in order; the last resort is any free port.
    nonisolated private static let ports: [UInt16] = [8080, 8081, 8082, 8088]

    public struct Timing: Sendable {
        /// How long a page's request for news waits before it's answered empty.
        var longPoll: Duration = .seconds(15)
        /// A visitor heard nothing from for this long has left. Longer than
        /// the long poll plus a slow network.
        var absence: Duration = .seconds(35)
        /// After the page says goodbye. A reload says it too, and is back sooner.
        var goodbye: Duration = .seconds(3)
        /// An unused page closes after this.
        var unused: Duration = .seconds(600)
        /// How long open pages get to hear that sharing ended.
        var farewell: Duration = .seconds(1)
        /// A visitor who lost the connection mid-upload can continue it for
        /// this long.
        var unfinishedUploads: Duration = .seconds(900)

        public init(
            longPoll: Duration = .seconds(15),
            absence: Duration = .seconds(35),
            goodbye: Duration = .seconds(3),
            unused: Duration = .seconds(600),
            farewell: Duration = .seconds(1),
            unfinishedUploads: Duration = .seconds(900)
        ) {
            self.longPoll = longPoll
            self.absence = absence
            self.goodbye = goodbye
            self.unused = unused
            self.farewell = farewell
            self.unfinishedUploads = unfinishedUploads
        }
    }

    private static let maxVisitors = 20
    private static let maxConnections = 100
    private static let maxFilesPerUpload = 5_000
    private static let maxText: Int64 = 100_000
    /// Left free, so a visitor can't fill the device up.
    private static let spareSpace: Int64 = 500 * 1024 * 1024

    // MARK: - State shown in the app

    public private(set) var status: BrowserAccessStatus = .off
    public private(set) var visitors: [BrowserVisitor] = []
    public private(set) var upload: BrowserUpload?
    public var scope: BrowserPageScope = .sharedOnly { didSet { revision += 1 } }
    @ObservationIgnored public var staysOnUnused = false { didSet { lastUsed = .now } }
    @ObservationIgnored public weak var events: (any BrowserAccessEvents)?

    // MARK: - Private state

    @ObservationIgnored private let history: () -> [TransferRecord]
    @ObservationIgnored private let thumbnails: any HistoryThumbnailGate
    @ObservationIgnored private let addresses: () -> [LocalAddress]
    @ObservationIgnored private let deviceNames: any DeviceNameGate
    @ObservationIgnored private let timing: Timing
    @ObservationIgnored private let folder: URL
    @ObservationIgnored private let keeper = BackgroundActivityKeeper.forTransfers()

    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var port: UInt16?
    /// The latest attempt to listen, so an older one's wait is ignored.
    @ObservationIgnored private var opening: UUID?
    @ObservationIgnored private var connections: [ObjectIdentifier: HTTPServerConnection] = [:]
    @ObservationIgnored private var sessions: [Session] = []
    /// Cookies of visitors who were removed or whose sharing ended, so their
    /// page can say so.
    @ObservationIgnored private var endedTokens: Set<String> = []
    @ObservationIgnored private var code = PairingCode()
    @ObservationIgnored private var linkToken = AccessToken.make(length: 16)
    @ObservationIgnored private var hostName = ""
    @ObservationIgnored private var isOn = false
    @ObservationIgnored private var isForeground = false
    @ObservationIgnored private var revision = 0
    @ObservationIgnored private var lastUsed = ContinuousClock.now
    @ObservationIgnored private var monitor: Task<Void, Never>?
    @ObservationIgnored private var closing: Task<Void, Never>?

    private final class Session {
        let id = UUID()
        let token = AccessToken.make(length: 40)
        let browser: BrowserDescription
        let joined = Date.now
        let folder: URL
        var emoji: String
        var name: String
        var names: Set<String> = []
        var entries: [BrowserPageEntry] = []
        var uploads: [String: Upload] = [:]
        /// Whole uploads that arrived, in case the page never heard the answer.
        var finishedUploads: Set<String> = []
        var isOnline = false
        var hasJoinedBefore = false
        var goneAfter = ContinuousClock.now
        /// The page was closed, so nobody is left to continue an upload.
        var hasClosedPage = false
        /// Downloads and uploads in progress.
        var transfers = 0

        struct Upload {
            let total: Int
            let asPhotos: Bool
            var files: [Int: BrowserUploadedFile] = [:]
            /// Files that haven't fully arrived.
            var parts: [Int: ResumableFile] = [:]
        }

        init(emoji: String, name: String, browser: BrowserDescription, root: URL) {
            self.emoji = emoji
            self.name = name
            self.browser = browser
            folder = root.appendingPathComponent(id.uuidString, isDirectory: true)
        }

        var visitor: BrowserVisitor { BrowserVisitor(id: id, emoji: emoji, name: name, browser: browser) }
    }

    public init(
        history: @escaping () -> [TransferRecord],
        thumbnails: any HistoryThumbnailGate,
        addresses: @escaping () -> [LocalAddress] = InterfaceAddresses.all,
        deviceNames: any DeviceNameGate = NetworkNameLookup(),
        timing: Timing = Timing(),
        folder: URL = FileManager.default.temporaryDirectory.appendingPathComponent("BrowserAccess", isDirectory: true)
    ) {
        self.history = history
        self.thumbnails = thumbnails
        self.addresses = addresses
        self.deviceNames = deviceNames
        self.timing = timing
        self.folder = folder
        // Left over from a run that ended without turning off.
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: - On and off

    public func turnOn() {
        guard !isOn else { return }
        isOn = true
        lastUsed = .now
        code = PairingCode()
        linkToken = AccessToken.make(length: 16)
        status = .starting
        if isForeground { open() }
    }

    public func turnOff() {
        guard isOn else { return }
        Self.log.info("turning off, \(self.sessions.count) visitor(s)")
        isOn = false
        opening = nil
        status = .off
        for session in sessions { end(session) }
        upload = nil
        updateScreenLock()
        closeAfterFarewell()
        try? FileManager.default.removeItem(at: folder)
    }

    public func resume(hostName: String) {
        self.hostName = hostName
        let isOpen = isForeground && listener != nil
        isForeground = true
        lastUsed = .now
        revision += 1
        if isOn, !isOpen { open() }
    }

    public func suspend() {
        guard isForeground else { return }
        isForeground = false
        opening = nil
        // The app forgets its devices when it leaves, so nobody is told.
        for session in sessions { session.isOnline = false }
        visitors = []
        publishUpload()
        updateScreenLock()
        guard isOn else { return }
        closeAfterFarewell()
    }

    public func refreshAddress() {
        guard listener != nil, port != nil, isForeground else { return }
        publishAddress()
    }

    /// Starts listening. Always with a fresh listener: iOS takes the old one's
    /// socket away while the app is suspended.
    private func open() {
        closing?.cancel()
        closing = nil
        keeper.hasActiveWork = false
        let candidates = port.map { [$0] + Self.ports } ?? Self.ports
        if let old = listener {
            // Its port is free only once it has fully closed. Open pages know
            // only that port, so it's worth waiting for.
            let opening = UUID()
            self.opening = opening
            listener = nil
            old.stateUpdateHandler = { [weak self] state in
                guard case .cancelled = state else { return }
                Task { @MainActor [weak self] in
                    guard let self, self.opening == opening, isOn, isForeground else { return }
                    listen(on: candidates)
                }
            }
            old.cancel()
        } else {
            listen(on: candidates)
        }
        startMonitor()
    }

    private func listen(on candidates: [UInt16]) {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        // Never reachable from the internet side of the phone.
        parameters.prohibitedInterfaceTypes = [.cellular]
        let wanted = candidates.first.flatMap(NWEndpoint.Port.init(rawValue:)) ?? .any
        guard let listener = try? NWListener(using: parameters, on: wanted) else {
            retryOrFail(candidates)
            return
        }
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            Task { @MainActor [weak self] in
                guard let self, let listener, self.listener === listener else { return }
                switch state {
                case .ready:
                    port = listener.port?.rawValue
                    Self.log.info("listening on port \(self.port ?? 0)")
                    publishAddress()
                case .failed(let error), .waiting(let error):
                    Self.log.error("port \(wanted.rawValue) not available: \(error.localizedDescription, privacy: .public)")
                    listener.cancel()
                    retryOrFail(candidates)
                default:
                    break
                }
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            Task { @MainActor [weak self] in self?.accept(connection) }
        }
        self.listener = listener
        listener.start(queue: .main)
    }

    private func retryOrFail(_ candidates: [UInt16]) {
        listener = nil
        if candidates.isEmpty {
            status = .failed
        } else {
            listen(on: Array(candidates.dropFirst()))
        }
    }

    private func publishAddress() {
        guard isOn, let port else { return }
        guard let address = LocalAddress.reachable(from: addresses()) else {
            status = .noNetwork
            return
        }
        let new = BrowserAccessStatus.on(BrowserAccessAddress(host: address.host, port: port, code: code.value, linkToken: linkToken))
        if status != new { status = new }
    }

    /// Open pages are waiting for news; they get a moment to hear that this
    /// device is going away. When the app only left the screen, downloads and
    /// uploads get to finish, for as long as iOS allows.
    private func closeAfterFarewell() {
        closing?.cancel()
        keeper.hasActiveWork = true
        closing = Task { [weak self, timing] in
            try? await Task.sleep(for: timing.farewell)
            while let self, !Task.isCancelled, isOn, connections.values.contains(where: { !$0.isIdle }) {
                try? await Task.sleep(for: .milliseconds(300))
            }
            guard let self, !Task.isCancelled else { return }
            listener?.cancel()
            listener = nil
            for connection in connections.values { connection.cancel() }
            monitor?.cancel()
            monitor = nil
            keeper.hasActiveWork = false
        }
    }

    private func startMonitor() {
        monitor?.cancel()
        monitor = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled, let self else { return }
                dropAbsentVisitors()
            }
        }
    }

    private func dropAbsentVisitors() {
        let now = ContinuousClock.now
        for session in sessions where session.isOnline && session.transfers == 0 && now > session.goneAfter {
            setOffline(session)
        }
        for session in sessions where !session.isOnline && isForeground && !session.uploads.isEmpty
            && now > session.goneAfter + timing.unfinishedUploads {
            discardUploads(of: session)
        }
        if visitors.isEmpty, !staysOnUnused, isForeground, now > lastUsed + timing.unused {
            Self.log.info("nobody used the page, closing it")
            turnOff()
        }
    }

    // MARK: - Visitors

    public func remove(_ visitor: BrowserVisitor) {
        guard let session = sessions.first(where: { $0.id == visitor.id }) else { return }
        end(session)
        // The link in its history, or a photo of the code, no longer works.
        code = PairingCode()
        linkToken = AccessToken.make(length: 16)
        publishAddress()
    }

    public func yieldName(_ name: String) {
        guard let session = sessions.first(where: { $0.visitor.displayName == name }) else { return }
        rename(session, to: session.name)
    }

    private func end(_ session: Session) {
        endedTokens.insert(session.token)
        sessions.removeAll { $0 === session }
        discardUploads(of: session)
        if session.isOnline { setOffline(session) }
        try? FileManager.default.removeItem(at: session.folder)
    }

    private func setOnline(_ session: Session) {
        session.goneAfter = .now + timing.absence
        guard isForeground, !session.isOnline else { return }
        // Someone may have taken the name while it was away.
        session.name = freeName(session.name, emoji: session.emoji, except: session)
        session.names.insert(session.visitor.displayName)
        session.isOnline = true
        publishUpload()
        let isReturning = session.hasJoinedBefore
        session.hasJoinedBefore = true
        visitors.append(session.visitor)
        updateScreenLock()
        events?.visitorJoined(session.visitor, isReturning: isReturning)
    }

    private func setOffline(_ session: Session) {
        session.isOnline = false
        // Otherwise it may be back, and continue where it was interrupted.
        if session.hasClosedPage { discardUploads(of: session) } else { publishUpload() }
        visitors.removeAll { $0.id == session.id }
        lastUsed = .now
        updateScreenLock()
        events?.visitorLeft(session.visitor)
    }

    private func rename(_ session: Session, to name: String) {
        let old = session.visitor
        session.name = freeName(name, emoji: session.emoji, except: session)
        session.names.insert(session.visitor.displayName)
        revision += 1
        guard session.visitor != old, let index = visitors.firstIndex(where: { $0.id == session.id }) else { return }
        visitors[index] = session.visitor
        events?.visitorRenamed(from: old, to: session.visitor)
    }

    /// `name`, numbered if another device or visitor already goes by it.
    private func freeName(_ name: String, emoji: String, except session: Session? = nil) -> String {
        let taken = (events?.namesInUse ?? []).subtracting(session.map { [$0.visitor.displayName] } ?? [])
            .union(sessions.filter { $0 !== session }.map(\.visitor.displayName))
            .union([hostName])
        guard taken.contains("\(emoji) \(name)") else { return name }
        return (2...).lazy.map { "\(name) \($0)" }.first { !taken.contains("\(emoji) \($0)") }!
    }

    private func makeSession(browser: BrowserDescription, networkName: String?) -> Session {
        let language = Bundle.main.preferredLocalizations.first ?? "en"
        let used = (events?.namesInUse ?? []).union(sessions.map(\.visitor.displayName)).union([hostName])
        let usedEmojis = Set(used.map { Peer(displayName: $0).emojiComponent })
        // An emoji nobody has, while there are any.
        let identity = (0..<30).lazy.map { _ in NameGenerator.generate(language: language) }
            .first { !usedEmojis.contains($0.emoji) } ?? NameGenerator.generate(language: language)
        let session = Session(
            emoji: identity.emoji,
            name: freeName(VisitorName.proposed(networkName: networkName, browser: browser) ?? identity.name, emoji: identity.emoji),
            browser: browser, root: folder
        )
        sessions.append(session)
        return session
    }

    /// iOS stops the server when the screen locks, so it stays lit while
    /// someone is on the page.
    private func updateScreenLock() {
        ScreenAwakeKeeper.shared.keepAwake(!visitors.isEmpty, for: .browserPage)
    }

    // MARK: - Sharing with a visitor

    public func share(text: String, with visitor: BrowserVisitor) {
        guard let session = sessions.first(where: { $0.id == visitor.id }) else { return }
        add(BrowserPageEntry(id: UUID(), date: .now, isReceived: true, emoji: hostEmoji, kind: .text, text: text, files: []), to: session)
    }

    public func share(
        _ files: [BrowserUploadedFile], asPhotos: Bool, with visitor: BrowserVisitor,
        onCompleted: @escaping @MainActor (Result<Void, TransferSendError>) -> Void
    ) -> [Progress] {
        guard let session = sessions.first(where: { $0.id == visitor.id }) else { return [] }
        let id = UUID()
        let progresses = files.map { _ in Progress(totalUnitCount: 100) }
        let target = session.folder.appendingPathComponent(id.uuidString, isDirectory: true)
        Task {
            // The originals may be gone once the send counts as finished.
            let copies = await Self.copy(files, to: target)
            guard !progresses.contains(where: \.isCancelled), copies != nil, sessions.contains(where: { $0 === session }) else {
                try? FileManager.default.removeItem(at: target)
                let failure: TransferSendError = progresses.contains(where: \.isCancelled) ? .cancelled
                    : copies == nil ? .sourceFileMissing : .peerUnreachable
                for _ in files { onCompleted(.failure(failure)) }
                return
            }
            add(BrowserPageEntry(
                id: id, date: .now, isReceived: true, emoji: hostEmoji,
                kind: asPhotos ? .photos : .files, text: nil, files: copies ?? []
            ), to: session)
            for progress in progresses {
                progress.completedUnitCount = progress.totalUnitCount
                onCompleted(.success(()))
            }
        }
        return progresses
    }

    private var hostEmoji: String { Peer(displayName: hostName).emojiComponent }

    private func add(_ entry: BrowserPageEntry, to session: Session) {
        session.entries.append(entry)
        revision += 1
    }

    /// Copies share their storage with the originals, so this is quick and
    /// takes no extra space. Nil when a file can't be read.
    @concurrent
    nonisolated private static func copy(_ files: [BrowserUploadedFile], to folder: URL) async -> [BrowserPageEntry.File]? {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return try files.enumerated().map { index, file in
                let name = SafeFileName.sanitize(file.name) ?? "file"
                // Numbered folders keep equal names apart.
                let place = folder.appendingPathComponent(String(index), isDirectory: true)
                try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
                let copy = place.appendingPathComponent(name)
                try FileManager.default.copyItem(at: file.url, to: copy)
                return BrowserPageEntry.File(url: copy, name: name, size: size(of: copy) ?? 0)
            }
        } catch {
            log.error("couldn't copy files for the page: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    nonisolated private static func size(of url: URL) -> Int64? {
        url.sizeOnDisk
    }

    /// Folders of the history, which don't change. The page asks all the time.
    private var folderSizes: [URL: Int64] = [:]

    private func knownSize(of url: URL) -> Int64? {
        guard url.isDirectory else { return Self.size(of: url) }
        if let known = folderSizes[url] { return known }
        folderSizes[url] = Self.size(of: url)
        return folderSizes[url]
    }

    /// A browser can't save a folder, so it gets one packed.
    private static func pageName(of file: BrowserPageEntry.File) -> String {
        file.url.isDirectory ? "\(file.name).zip" : file.name
    }

    // MARK: - Requests

    private func accept(_ connection: NWConnection) {
        if connections.count >= Self.maxConnections {
            guard let idle = connections.first(where: { $0.value.isIdle }) else {
                connection.cancel()
                return
            }
            idle.value.cancel()
        }
        let handler = HTTPServerConnection(connection)
        connections[ObjectIdentifier(handler)] = handler
        Task { [weak self] in
            await handler.serve { [weak self] request in
                await self?.answer(request) ?? .respond(.status(503))
            }
            self?.connections[ObjectIdentifier(handler)] = nil
        }
    }

    private func answer(_ request: HTTPServerRequest) async -> BrowserAnswer {
        guard isOwnAddress(request) else { return .respond(.status(403)) }
        switch (request.method, request.path) {
        case ("GET", "/"):
            return .respond(HTTPServerResponse(
                headers: [("Content-Type", "text/html; charset=utf-8")],
                body: .data(BrowserPage.html(acceptLanguage: request.headers["accept-language"]))
            ))
        case ("GET", "/page.js"):
            return .respond(HTTPServerResponse(headers: [("Content-Type", "text/javascript; charset=utf-8")], body: .data(BrowserPage.script)))
        case ("GET", "/page.css"):
            return .respond(HTTPServerResponse(headers: [("Content-Type", "text/css; charset=utf-8")], body: .data(BrowserPage.style)))
        case ("POST", "/api/join"):
            let userAgent = request.headers["user-agent"] ?? ""
            let sender = request.sender
            return .readBody(limit: 1_000) { [weak self] in await self?.join($0, userAgent: userAgent, from: sender) ?? .status(503) }
        default:
            break
        }

        guard request.path.hasPrefix("/api/") else { return .respond(.status(404)) }
        let token = request.cookie(Self.cookieName) ?? ""
        guard isOn, let session = sessions.first(where: { AccessToken.matches($0.token, token) }) else {
            return .respond(.json(["ended": endedTokens.contains(token)], status: 401))
        }
        if request.path == "/api/leave" {
            session.goneAfter = .now + timing.goodbye
            session.hasClosedPage = true
            return .respond(.status(204))
        }
        session.hasClosedPage = false
        setOnline(session)

        let parts = request.path.split(separator: "/").map(String.init)
        switch (request.method, parts.dropFirst().first ?? "") {
        case ("GET", "state"):
            return .respond(await state(for: session, since: request.query["since"]))
        case ("POST", "text"):
            return .readBody(limit: Self.maxText) { [weak self] in self?.receiveText($0, from: session) ?? .status(503) }
        case ("POST", "name"):
            return .readBody(limit: 1_000) { [weak self] in self?.receiveName($0, from: session) ?? .status(503) }
        case ("POST", "cancel"):
            discardUpload(request.query["transfer"] ?? "", of: session)
            return .respond(.status(204))
        case ("GET", "upload"):
            return .respond(uploadProgress(request, from: session))
        case ("PUT", "upload"):
            return receiveFile(request, from: session)
        case ("GET", "file"), ("GET", "thumb"), ("GET", "preview"), ("GET", "zip"):
            return .respond(await file(parts, request: request, for: session))
        default:
            return .respond(.status(404))
        }
    }

    /// The Host header must be one of this device's addresses. A website that
    /// points its own name at this device (DNS rebinding) is refused, and so is
    /// a change requested from another site's page.
    private func isOwnAddress(_ request: HTTPServerRequest) -> Bool {
        guard let port, let host = request.headers["host"] else { return false }
        let own = Set(addresses().map(\.host)).union(["127.0.0.1", "localhost"])
        guard own.contains(where: { host == "\($0):\(port)" }) else { return false }
        guard request.method != "GET", let origin = request.headers["origin"] else { return true }
        return origin == "http://\(host)"
    }

    private func join(_ body: Data, userAgent: String, from sender: String?) async -> HTTPServerResponse {
        struct Join: Decodable { var link: String?; var code: String?; var touch: Bool? }
        struct Refusal: Encodable { var error: String; var seconds: Int? }
        guard isOn, isForeground, let join = try? JSONDecoder().decode(Join.self, from: body) else { return .status(400) }
        if let link = join.link {
            guard AccessToken.matches(link, linkToken) else { return .json(Refusal(error: "link"), status: 403) }
        } else {
            let answer = code.check(join.code ?? "")
            publishAddress()
            switch answer {
            case .accepted: break
            case .wrong: return .json(Refusal(error: "code"), status: 403)
            case .locked(let seconds): return .json(Refusal(error: "locked", seconds: seconds), status: 429)
            }
        }
        var networkName: String?
        if let sender { networkName = await deviceNames.name(ofDeviceAt: sender) }
        guard isOn, isForeground else { return .status(503) }
        // Make room by forgetting whoever left longest ago.
        if sessions.count >= Self.maxVisitors {
            guard let idle = sessions.first(where: { !$0.isOnline }) else { return .status(503) }
            end(idle)
        }
        let session = makeSession(
            browser: BrowserDescription(userAgent: userAgent, hasTouch: join.touch ?? false), networkName: networkName)
        setOnline(session)
        return HTTPServerResponse(status: 204, headers: [
            ("Set-Cookie", "\(Self.cookieName)=\(session.token); Path=/; HttpOnly; SameSite=Strict"),
        ])
    }

    // MARK: - What the page shows

    private struct PageState: Encodable {
        struct Person: Encodable { let emoji: String; let name: String }
        struct File: Encodable { let name: String; let size: Int64; let isVideo: Bool }
        struct Entry: Encodable {
            let id: UUID
            let date: Date
            let isReceived: Bool
            let emoji: String
            let kind: BrowserPageEntry.Kind
            let text: String?
            let files: [File]
        }
        let version: String
        var away = false
        let host: Person
        let me: Person
        let entries: [Entry]
    }

    /// Answers when there's something new since `version`, or after a while.
    private func state(for session: Session, since version: String?) async -> HTTPServerResponse {
        let deadline = ContinuousClock.now + timing.longPoll
        while isOn, isForeground, version == self.version(for: session), ContinuousClock.now < deadline,
              sessions.contains(where: { $0 === session }) {
            try? await Task.sleep(for: .milliseconds(200))
        }
        guard isOn, sessions.contains(where: { $0 === session }) else { return .json(["ended": true], status: 401) }
        guard isForeground else { return .status(503) }
        session.goneAfter = max(session.goneAfter, .now + timing.goodbye)
        let host = Peer(displayName: hostName)
        return .json(PageState(
            version: self.version(for: session),
            host: .init(emoji: host.emojiComponent, name: host.nameComponent),
            me: .init(emoji: session.emoji, name: session.name),
            entries: entries(for: session).map { entry in
                .init(id: entry.id, date: entry.date, isReceived: entry.isReceived, emoji: entry.emoji,
                      kind: entry.kind, text: entry.text,
                      files: entry.files.map { .init(name: Self.pageName(of: $0), size: $0.size, isVideo: $0.isVideo) })
            }
        ))
    }

    private func version(for session: Session) -> String {
        let past = scope == .allHistory ? history() : []
        return "\(revision).\(past.count).\(past.first?.id.uuidString.prefix(8) ?? "")"
    }

    private func entries(for session: Session) -> [BrowserPageEntry] {
        BrowserPageEntry.page(
            own: session.entries, history: scope == .allHistory ? history() : [], scope: scope,
            names: session.names, joined: session.joined, size: knownSize
        )
    }

    /// `/api/file/<entry>/<index>`, the same with `thumb` or `preview`, and
    /// `/api/zip/<entry>`. With `as=jpeg`, photos other devices may not be able
    /// to open come as JPEGs; with `play=1`, a video plays in the page.
    /// Looked up among what this visitor may see at this moment, so nothing
    /// else on the device can be asked for.
    private func file(_ parts: [String], request: HTTPServerRequest, for session: Session) async -> HTTPServerResponse {
        guard parts.count >= 3, let id = UUID(uuidString: parts[2]),
              let entry = entries(for: session).first(where: { $0.id == id }) else { return .status(404) }
        let asJPEG = request.query["as"] == "jpeg"
        let converted = session.folder.appendingPathComponent("jpeg-\(entry.id.uuidString)", isDirectory: true)
        if parts[1] == "zip" {
            let files = asJPEG ? await Self.jpegs(entry.files, in: converted) : entry.files.map { ($0.name, $0.url) }
            guard let zip = await Self.zip(files) else { return .status(500) }
            let name = "FileTransfer \(entry.date.formatted(.iso8601.year().month().day())).zip"
            keepTransferring(session, bytes: zip.size)
            return HTTPServerResponse(headers: [("Content-Type", "application/zip"), Self.attachment(name)], body: .zip(zip))
        }
        guard parts.count == 4, let index = Int(parts[3]), entry.files.indices.contains(index) else { return .status(404) }
        var file = entry.files[index]
        if parts[1] != "file" {
            let data = parts[1] == "preview" ? await PagePhotos.preview(of: file.url) : await thumbnails.thumbnail(for: file.url)
            guard let data else { return .status(404) }
            return HTTPServerResponse(
                headers: [("Content-Type", "image/jpeg"), ("Cache-Control", "private, max-age=86400")], body: .data(data)
            )
        }
        if file.url.isDirectory {
            guard let zip = await Self.zip([(file.name, file.url)]) else { return .status(500) }
            keepTransferring(session, bytes: zip.size)
            return HTTPServerResponse(
                headers: [("Content-Type", "application/zip"), Self.attachment(Self.pageName(of: file))], body: .zip(zip))
        }
        if asJPEG, PagePhotos.isHEIC(file.name) {
            let url = await PagePhotos.jpeg(of: file.url, in: converted.appendingPathComponent(String(index), isDirectory: true))
            if url != file.url {
                file = .init(url: url, name: PagePhotos.jpegName(file.name), size: Self.size(of: url) ?? 0)
            }
        }
        let type = UTType(filenameExtension: file.url.pathExtension)
        let plays = request.query["play"] == "1" && type?.conforms(to: .audiovisualContent) == true
        var response = HTTPServerResponse(headers: [
            // Browsers refuse Apple's name for a format they can play.
            ("Content-Type", plays && type?.conforms(to: .quickTimeMovie) == true
                ? "video/mp4" : type?.preferredMIMEType ?? "application/octet-stream"),
            ("Accept-Ranges", "bytes"),
        ])
        // Saved, never opened as a page of this site.
        if !plays { response.headers.append(Self.attachment(file.name)) }
        switch ByteRange.parse(request.headers["range"], size: file.size) {
        case .whole:
            response.body = .file(file.url, range: 0..<file.size)
        case .part(let range):
            response.status = 206
            response.headers.append(("Content-Range", "bytes \(range.lowerBound)-\(range.upperBound - 1)/\(file.size)"))
            response.body = .file(file.url, range: range)
        case .unsatisfiable:
            response = .status(416)
            response.headers = [("Content-Range", "bytes */\(file.size)")]
        }
        keepTransferring(session, bytes: response.contentLength)
        return response
    }

    /// A browser that downloads a big file may be asked for nothing else for a
    /// while, e.g. on a phone that has the page in the background. Assumes at
    /// least 1 MB/s, for at most 10 minutes.
    private func keepTransferring(_ session: Session, bytes: Int64) {
        let seconds = min(600, bytes / 1_000_000)
        session.goneAfter = max(session.goneAfter, .now + timing.absence + .seconds(seconds))
    }

    /// A few at a time: a photo takes about 50 MB while it's converted.
    @concurrent
    nonisolated private static func jpegs(_ files: [BrowserPageEntry.File], in folder: URL) async -> [(String, URL)] {
        await withTaskGroup(of: (Int, String, URL).self) { group in
            var results = files.map { ($0.name, $0.url) }
            var waiting = files.enumerated().filter { PagePhotos.isHEIC($0.element.name) }[...]
            func startNext() {
                guard let (index, file) = waiting.popFirst() else { return }
                group.addTask {
                    let url = await PagePhotos.jpeg(of: file.url, in: folder.appendingPathComponent(String(index), isDirectory: true))
                    return (index, url == file.url ? file.name : PagePhotos.jpegName(file.name), url)
                }
            }
            for _ in 0..<3 { startNext() }
            for await (index, name, url) in group {
                results[index] = (name, url)
                startNext()
            }
            return results
        }
    }

    @concurrent
    nonisolated private static func zip(_ files: [(String, URL)]) async -> StoredZip? {
        try? StoredZip(files: files.map { (name: $0.0, url: $0.1) })
    }

    public nonisolated static func attachment(_ name: String) -> (String, String) {
        let plain = String(name.unicodeScalars.map { $0.isASCII && $0 != "\"" && $0 != "\\" && $0.value >= 32 ? Character($0) : "_" })
        let encoded = name.addingPercentEncoding(withAllowedCharacters: .alphanumerics.intersection(.init(charactersIn: "\0"..."\u{7F}"))) ?? plain
        return ("Content-Disposition", "attachment; filename=\"\(plain)\"; filename*=UTF-8''\(encoded)")
    }

    // MARK: - What visitors send

    private func receiveText(_ body: Data, from session: Session) -> HTTPServerResponse {
        struct Text: Decodable { let text: String }
        guard let text = (try? JSONDecoder().decode(Text.self, from: body))?.text
            .trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return .status(400) }
        add(BrowserPageEntry(id: UUID(), date: .now, isReceived: false, emoji: session.emoji, kind: .text, text: text, files: []), to: session)
        events?.visitorSent(text: text, from: session.visitor)
        return .status(204)
    }

    private func receiveName(_ body: Data, from session: Session) -> HTTPServerResponse {
        struct Name: Decodable { let name: String }
        guard let raw = (try? JSONDecoder().decode(Name.self, from: body))?.name,
              let name = SafeFileName.sanitize(raw).map({ String($0.prefix(VisitorName.maxLength)).trimmingCharacters(in: .whitespaces) }),
              !name.isEmpty else { return .status(400) }
        rename(session, to: name)
        return .status(204)
    }

    private func receiveFile(_ request: HTTPServerRequest, from session: Session) -> BrowserAnswer {
        guard let transfer = request.query["transfer"], SafeFileName.isSafeIdentifier(transfer),
              let index = request.query["index"].flatMap(Int.init), let total = request.query["total"].flatMap(Int.init),
              (1...Self.maxFilesPerUpload).contains(total), (0..<total).contains(index),
              request.headers["content-length"] != nil else { return .respond(.status(400)) }
        guard hasRoom(for: request.contentLength) else { return .respond(.status(413)) }
        let offset = request.query["offset"].flatMap(Int64.init) ?? 0
        let name = request.query["name"].flatMap(SafeFileName.sanitize) ?? "file"
        if session.uploads[transfer] == nil {
            session.uploads[transfer] = .init(total: total, asPhotos: request.query["photos"] == "1")
        }
        publishUpload()

        let file: ResumableFile
        if let begun = session.uploads[transfer]?.parts[index] {
            file = begun
        } else {
            let ext = SafeFileName.sanitizeExtension((name as NSString).pathExtension)
            file = ResumableFile(url: FileManager.default.temporaryDirectory.appendingPathComponent("\(LeftoverFiles.fromBrowser)\(UUID().uuidString).\(ext)"))
            session.uploads[transfer]?.parts[index] = file
        }
        session.transfers += 1
        return .saveBody(file, offset: offset) { [weak self] saved in
            session.transfers -= 1
            session.goneAfter = .now + (self?.timing.absence ?? .zero)
            guard let self, saved, session.uploads[transfer]?.parts[index] === file else { return .status(400) }
            session.uploads[transfer]?.parts[index] = nil
            return await finishFile(BrowserUploadedFile(url: file.url, name: name), index: index, of: transfer, from: session)
        }
    }

    /// What a page asks after an interruption: how much of a file is here.
    private func uploadProgress(_ request: HTTPServerRequest, from session: Session) -> HTTPServerResponse {
        struct Answer: Encodable { var isKnown = false; var isDone = false; var received: Int64 = 0 }
        guard let transfer = request.query["transfer"], let index = request.query["index"].flatMap(Int.init) else { return .status(400) }
        if session.finishedUploads.contains(transfer) { return .json(Answer(isKnown: true, isDone: true)) }
        guard let upload = session.uploads[transfer] else { return .json(Answer()) }
        return .json(Answer(isKnown: true, isDone: upload.files[index] != nil, received: upload.parts[index]?.received ?? 0))
    }

    private func finishFile(_ file: BrowserUploadedFile, index: Int, of transfer: String, from session: Session) async -> HTTPServerResponse {
        guard session.uploads[transfer] != nil else {
            // Cancelled, or the visitor was removed, while it was arriving.
            try? FileManager.default.removeItem(at: file.url)
            return .status(400)
        }
        if let replaced = session.uploads[transfer]?.files.updateValue(file, forKey: index) {
            try? FileManager.default.removeItem(at: replaced.url)
        }
        publishUpload()
        guard let done = session.uploads[transfer], done.files.count == done.total else { return .status(204) }
        session.uploads[transfer] = nil
        session.finishedUploads.insert(transfer)
        publishUpload()

        let files = done.files.sorted { $0.key < $1.key }.map(\.value)
        let id = UUID()
        // The app may move the originals, so the page keeps its own copies.
        if let copies = await Self.copy(files, to: session.folder.appendingPathComponent(id.uuidString, isDirectory: true)) {
            add(BrowserPageEntry(id: id, date: .now, isReceived: false, emoji: session.emoji,
                                 kind: done.asPhotos ? .photos : .files, text: nil, files: copies), to: session)
        }
        events?.visitorSent(files, asPhotos: done.asPhotos, from: session.visitor)
        return .status(204)
    }

    private func discardUpload(_ transfer: String, of session: Session) {
        let upload = session.uploads.removeValue(forKey: transfer)
        for file in upload?.files.values ?? [:].values { try? FileManager.default.removeItem(at: file.url) }
        for part in upload?.parts.values ?? [:].values { part.remove() }
        publishUpload()
    }

    private func discardUploads(of session: Session) {
        for transfer in session.uploads.keys { discardUpload(transfer, of: session) }
    }

    private func publishUpload() {
        let current = sessions.lazy.filter(\.isOnline).compactMap { session in
            session.uploads.values.first.map {
                BrowserUpload(senderName: session.visitor.displayName, receivedCount: $0.files.count, totalCount: $0.total)
            }
        }.first
        if upload != current { upload = current }
    }

    private func hasRoom(for length: Int64) -> Bool {
        let values = try? FileManager.default.temporaryDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        guard let available = values?.volumeAvailableCapacityForImportantUsage, available > 0 else { return true }
        return length <= available - Self.spareSpace
    }
}
