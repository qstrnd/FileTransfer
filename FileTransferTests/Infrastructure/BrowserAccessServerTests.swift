@testable import CoreNetworking
@testable import CoreUtilities
@testable import DataExchange
@testable import Domain
@testable import FileTransfer
import Foundation
import Network
@testable import ShareHandoff
import Testing
@testable import TransferFeature
import UIKit

/// End to end over loopback: the real server, asked by URLSession the way the
/// web page asks it.
@MainActor
@Suite(.serialized)
final class BrowserAccessServerTests {

    private struct NoThumbnails: HistoryThumbnailGate {
        func thumbnail(for url: URL) async -> Data? { nil }
        func prefetch(_ urls: [URL]) {}
    }

    private final class Events: BrowserAccessEvents {
        var namesInUse: Set<String> = []
        var joined: [(BrowserVisitor, Bool)] = []
        var left: [BrowserVisitor] = []
        var renamed: [String] = []
        var texts: [String] = []
        var files: [(files: [BrowserUploadedFile], asPhotos: Bool)] = []
        func visitorJoined(_ visitor: BrowserVisitor, isReturning: Bool) { joined.append((visitor, isReturning)) }
        func visitorLeft(_ visitor: BrowserVisitor) { left.append(visitor) }
        func visitorRenamed(from old: BrowserVisitor, to new: BrowserVisitor) { renamed.append(new.displayName) }
        func visitorSent(text: String, from visitor: BrowserVisitor) { texts.append(text) }
        func visitorSent(_ files: [BrowserUploadedFile], asPhotos: Bool, from visitor: BrowserVisitor) { self.files.append((files, asPhotos)) }
    }

    private struct State: Decodable {
        struct File: Decodable { let name: String; let size: Int64 }
        struct Entry: Decodable { let id: UUID; let isReceived: Bool; let kind: String; let text: String?; let files: [File] }
        struct Person: Decodable { let emoji: String; let name: String }
        let version: String
        let me: Person
        let entries: [Entry]
    }

    /// One browser: keeps its cookie itself, since URLSession shares cookies
    /// of one host between ports.
    private final class Browser {
        let base: String
        var cookie: String?
        init(_ base: String) { self.base = base }

        func send(
            _ method: String, _ path: String, body: Data? = nil, headers: [String: String] = [:]
        ) async throws -> (status: Int, data: Data, headers: [AnyHashable: Any]) {
            var request = URLRequest(url: URL(string: base + path)!)
            request.httpMethod = method
            request.httpShouldHandleCookies = false
            request.httpBody = body
            for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
            if let cookie { request.setValue(cookie, forHTTPHeaderField: "Cookie") }
            let (data, response) = try await URLSession.shared.data(for: request)
            let http = try #require(response as? HTTPURLResponse)
            if let new = http.value(forHTTPHeaderField: "Set-Cookie") { cookie = new.split(separator: ";").first.map(String.init) }
            return (http.statusCode, data, http.allHeaderFields)
        }

        func join(_ secret: [String: String]) async throws -> Int {
            try await send("POST", "/api/join", body: JSONEncoder().encode(secret)).status
        }

        func state(since version: String? = nil) async throws -> State {
            let answer = try await send("GET", "/api/state" + (version.map { "?since=\($0)" } ?? ""))
            try #require(answer.status == 200)
            return try JSONDecoder().decode(State.self, from: answer.data)
        }
    }

    private let events = Events()
    private var history: [TransferRecord] = []
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("BrowserAccessTests-\(UUID().uuidString)")
    /// Knows one device: the one the tests run on.
    private final class Names: DeviceNameGate, @unchecked Sendable {
        var name: String?
        func name(ofDeviceAt address: String) async -> String? { address == "127.0.0.1" ? name : nil }
    }
    private let names = Names()
    private lazy var server = BrowserAccessServer(
        history: { [unowned self] in history }, thumbnails: NoThumbnails(),
        // TEST-NET: never this machine's, so only the tests' Host is allowed.
        addresses: { [LocalAddress(interface: "en0", host: "192.0.2.1")] },
        deviceNames: names,
        timing: .init(longPoll: .milliseconds(300), farewell: .milliseconds(300)),
        folder: folder
    )

    deinit { try? FileManager.default.removeItem(at: folder) }

    private func start() async throws -> BrowserAccessAddress {
        server.events = events
        server.resume(hostName: "🐟 Fish")
        server.turnOn()
        return try await address()
    }

    private func address() async throws -> BrowserAccessAddress {
        try await waitUntil { if case .on = self.server.status { true } else { false } }
        guard case .on(let address) = server.status else { throw CancellationError() }
        return address
    }

    private func browser(_ address: BrowserAccessAddress) -> Browser { Browser("http://127.0.0.1:\(address.port)") }

    private func joinedBrowser(_ address: BrowserAccessAddress) async throws -> Browser {
        let browser = browser(address)
        try #require(try await browser.join(["link": address.linkToken]) == 204)
        return browser
    }

    /// Counts polls instead of time (see AGENTS.md, Tests & CI).
    private func waitUntil(_ condition: () -> Bool) async throws {
        var polls = 0
        while !condition(), polls < 1_000 {
            polls += 1
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(condition())
    }

    private func file(_ name: String, _ text: String) throws -> BrowserUploadedFile {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(UUID().uuidString)
        try Data(text.utf8).write(to: url)
        return BrowserUploadedFile(url: url, name: name)
    }

    // MARK: - Getting in

    @Test func thePageOpensButShowsNothingWithoutTheCode() async throws {
        let address = try await start()
        defer { server.turnOff() }
        let browser = browser(address)
        let page = try await browser.send("GET", "/")
        #expect(page.status == 200)
        #expect(!String(decoding: page.data, as: UTF8.self).contains("Fish"), "anyone on the network can open it")
        #expect((page.headers["Content-Security-Policy"] as? String)?.contains("script-src 'self'") == true)
        #expect(try await browser.send("GET", "/page.js").data.isEmpty == false)
        #expect(try await browser.send("GET", "/page.css").data.isEmpty == false)
        for path in ["/api/state", "/api/zip/\(UUID())", "/api/file/\(UUID())/0"] {
            #expect(try await browser.send("GET", path).status == 401)
        }
        #expect(try await browser.send("POST", "/api/text", body: Data(#"{"text":"hi"}"#.utf8)).status == 401)
        #expect(events.joined.isEmpty && events.texts.isEmpty)
        #expect(try await browser.send("GET", "/etc/passwd").status == 404)
    }

    @Test func theCodeOrTheLinkLetsAVisitorIn() async throws {
        let address = try await start()
        defer { server.turnOff() }
        let guest = browser(address)
        #expect(try await guest.join(["code": address.code == "0000" ? "1111" : "0000"]) == 403)
        #expect(try await guest.join(["link": "k7m2p9x4c6w3h8n5"]) == 403)
        #expect(try await guest.join(["code": address.code]) == 204)
        #expect(events.joined.count == 1)
        _ = try await joinedBrowser(address)
        #expect(server.visitors.count == 2)
        #expect(Set(server.visitors.map(\.displayName)).count == 2)
    }

    @Test func guessingTheCodeIsStopped() async throws {
        let address = try await start()
        defer { server.turnOff() }
        let guest = browser(address)
        for _ in 1..<PairingCode.attemptsBeforeLock { #expect(try await guest.join(["code": "x"]) == 403) }
        #expect(try await guest.join(["code": "x"]) == 429)
        #expect(try await guest.join(["code": address.code]) == 429)
        // Someone with the QR code isn't held up by it.
        #expect(try await guest.join(["link": address.linkToken]) == 204)
    }

    @Test func otherSitesCantUseAVisitorsBrowser() async throws {
        let address = try await start()
        defer { server.turnOff() }
        let visitor = try await joinedBrowser(address)
        #expect(try await visitor.send("GET", "/api/state", headers: ["Host": "evil.example:\(address.port)"]).status == 403)
        #expect(try await visitor.send(
            "POST", "/api/text", body: Data(#"{"text":"hi"}"#.utf8), headers: ["Origin": "http://evil.example"]
        ).status == 403)
        #expect(events.texts.isEmpty)
    }

    // MARK: - Sharing

    @Test func aVisitorSeesOnlyWhatItWasSent() async throws {
        history = [TransferRecord(peers: [Peer(displayName: "🦊 Fox")], date: .distantPast, direction: .sent, type: .text, detail: "private")]
        let address = try await start()
        defer { server.turnOff() }
        let owl = try await joinedBrowser(address)
        let cat = try await joinedBrowser(address)
        server.share(text: "for the first", with: events.joined[0].0)
        #expect(try await owl.state().entries.map(\.text) == ["for the first"])
        #expect(try await cat.state().entries.isEmpty)

        server.scope = .allHistory
        #expect(try await cat.state().entries.map(\.text) == ["private"])
        server.scope = .sharedOnly
        #expect(try await cat.state().entries.isEmpty)
    }

    @Test func filesDownloadWholeInPartsAndAsAnArchive() async throws {
        let address = try await start()
        defer { server.turnOff() }
        let visitor = try await joinedBrowser(address)
        let other = try await joinedBrowser(address)
        var results = 0
        let progress = server.share(
            [try file("Übung.txt", "hello"), try file("../b\".txt", "world")], asPhotos: false, with: events.joined[0].0
        ) { if case .success = $0 { results += 1 } }
        #expect(progress.count == 2)
        try await waitUntil { results == 2 }

        let entry = try #require(try await visitor.state().entries.first)
        #expect(entry.kind == "files" && entry.isReceived)
        #expect(entry.files.map(\.size) == [5, 5])
        #expect(entry.files.allSatisfy { !$0.name.contains("/") })

        let whole = try await visitor.send("GET", "/api/file/\(entry.id)/0")
        #expect(String(decoding: whole.data, as: UTF8.self) == "hello")
        #expect((whole.headers["Content-Disposition"] as? String)?.hasPrefix("attachment") == true)
        let part = try await visitor.send("GET", "/api/file/\(entry.id)/1", headers: ["Range": "bytes=1-2"])
        #expect(part.status == 206 && String(decoding: part.data, as: UTF8.self) == "or")
        let archive = try await visitor.send("GET", "/api/zip/\(entry.id)")
        #expect(archive.data.prefix(4) == Data([0x50, 0x4b, 0x03, 0x04]))

        // Knowing the address of someone else's file isn't enough.
        #expect(try await other.send("GET", "/api/file/\(entry.id)/0").status == 404)
        #expect(try await visitor.send("GET", "/api/file/\(entry.id)/2").status == 404)
    }

    /// A browser can't save a folder, so it gets an archive of it.
    @Test func aFolderDownloadsAsAnArchive() async throws {
        let address = try await start()
        defer { server.turnOff() }
        let visitor = try await joinedBrowser(address)
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("hello".utf8).write(to: folder.appending(path: "a.txt"))
        var isDone = false
        _ = server.share([BrowserUploadedFile(url: folder, name: "Trip")], asPhotos: false, with: events.joined[0].0) { _ in isDone = true }
        try await waitUntil { isDone }

        let entry = try #require(try await visitor.state().entries.first)
        #expect(entry.files.map(\.name) == ["Trip.zip"] && entry.files.map(\.size) == [5])
        for path in ["file/\(entry.id)/0", "zip/\(entry.id)"] {
            let archive = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).zip")
            try await visitor.send("GET", "/api/\(path)").data.write(to: archive)
            let unpacked = try #require(await FolderUnpacker.unpack(archive, named: "Trip"))
            #expect(try String(contentsOf: unpacked.appending(path: "a.txt"), encoding: .utf8) == "hello")
        }
    }

    @Test func newsArrivesWithoutAskingAgain() async throws {
        let address = try await start()
        defer { server.turnOff() }
        let visitor = try await joinedBrowser(address)
        let version = try await visitor.state().version
        #expect(try await visitor.state(since: version).version == version)
        server.share(text: "new", with: events.joined[0].0)
        #expect(try await visitor.state(since: version).entries.map(\.text) == ["new"])
    }

    // MARK: - Receiving

    @Test func anUploadArrivesTogetherOnceItIsComplete() async throws {
        let address = try await start()
        defer { server.turnOff() }
        let visitor = try await joinedBrowser(address)
        func put(_ index: Int, _ name: String) async throws -> Int {
            try await visitor.send(
                "PUT", "/api/upload?transfer=abc&index=\(index)&total=2&photos=1&name=\(name)", body: Data("photo\(index)".utf8)
            ).status
        }
        #expect(try await put(1, "a%20b%2Bc.jpg") == 204)
        #expect(events.files.isEmpty)
        #expect(server.upload == BrowserUpload(senderName: server.visitors[0].displayName, receivedCount: 1, totalCount: 2))
        #expect(try await put(0, "..%2Fa.jpg") == 204)
        let received = try #require(events.files.first)
        defer { for file in received.files { try? FileManager.default.removeItem(at: file.url) } }
        #expect(received.asPhotos)
        #expect(received.files.count == 2 && received.files[1].name == "a b+c.jpg")
        #expect(!received.files[0].name.contains("/"))
        #expect(try Data(contentsOf: received.files[0].url) == Data("photo0".utf8))
        #expect(server.upload == nil)
        #expect(try await visitor.state().entries.first?.isReceived == false)
    }

    @Test func aCancelledUploadLeavesNothing() async throws {
        let address = try await start()
        defer { server.turnOff() }
        let visitor = try await joinedBrowser(address)
        _ = try await visitor.send("PUT", "/api/upload?transfer=abc&index=0&total=2&photos=0&name=a.txt", body: Data("a".utf8))
        #expect(server.upload != nil)
        _ = try await visitor.send("POST", "/api/cancel?transfer=abc")
        #expect(server.upload == nil && events.files.isEmpty)
        #expect(try await visitor.state().entries.isEmpty)
    }

    /// Half a file arrives, then the connection breaks and the visitor counts
    /// as away. It comes back and sends only the rest.
    @Test func anInterruptedUploadContinuesWhereItStopped() async throws {
        let address = try await start()
        defer { server.turnOff() }
        let visitor = try await joinedBrowser(address)
        let path = "/api/upload?transfer=abc&index=0&total=1&photos=0&name=a.txt"
        let socket = NWConnection(host: "127.0.0.1", port: .init(rawValue: address.port)!, using: .tcp)
        socket.start(queue: .main)
        let half = "PUT \(path) HTTP/1.1\r\nHost: 127.0.0.1:\(address.port)\r\nCookie: \(visitor.cookie ?? "")\r\nContent-Length: 10\r\n\r\nhello"
        socket.send(content: Data(half.utf8), completion: .contentProcessed { _ in })

        struct Progress: Decodable { let isKnown: Bool; let isDone: Bool; let received: Int64 }
        func progress() async throws -> Progress {
            try JSONDecoder().decode(Progress.self, from: await visitor.send("GET", path).data)
        }
        var polls = 0
        while try await progress().received < 5, polls < 1_000 {
            polls += 1
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(try await progress().received == 5)
        socket.cancel()

        #expect(try await visitor.send("PUT", path + "&offset=9", body: Data("x".utf8)).status == 400)
        #expect(try await progress().received == 5)
        #expect(try await visitor.send("PUT", path + "&offset=5", body: Data("world".utf8)).status == 204)
        let file = try #require(events.files.first?.files.first)
        defer { try? FileManager.default.removeItem(at: file.url) }
        #expect(try String(contentsOf: file.url, encoding: .utf8) == "helloworld")
        // The page may have missed the answer and ask again.
        #expect(try await progress().isDone)
    }

    @Test func anIPhonePhotoCanBeSavedAsAJPEG() async throws {
        let address = try await start()
        defer { server.turnOff() }
        let visitor = try await joinedBrowser(address)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let photo = folder.appendingPathComponent("IMG_1.HEIC")
        let image = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 20)).image { context in
            UIColor.orange.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 20))
        }
        try #require(image.heicData()).write(to: photo)
        var isShared = false
        _ = server.share([BrowserUploadedFile(url: photo, name: "IMG_1.HEIC")], asPhotos: true, with: events.joined[0].0) { _ in isShared = true }
        try await waitUntil { isShared }
        let id = try #require(try await visitor.state().entries.first).id

        let original = try await visitor.send("GET", "/api/file/\(id)/0")
        #expect(original.headers["Content-Type"] as? String == "image/heic")
        let jpeg = try await visitor.send("GET", "/api/file/\(id)/0?as=jpeg")
        #expect(jpeg.headers["Content-Type"] as? String == "image/jpeg")
        #expect((jpeg.headers["Content-Disposition"] as? String)?.contains("IMG_1.jpg") == true)
        #expect(jpeg.data.prefix(2) == Data([0xff, 0xd8]))
        #expect(UIImage(data: jpeg.data)?.size.width == UIImage(data: original.data)?.size.width)
        let archive = try await visitor.send("GET", "/api/zip/\(id)?as=jpeg")
        #expect(archive.data.range(of: Data("IMG_1.jpg".utf8)) != nil)
        #expect(try await visitor.send("GET", "/api/preview/\(id)/0").data.prefix(2) == Data([0xff, 0xd8]))
    }

    @Test func aVisitorStartsWithItsDevicesName() async throws {
        let address = try await start()
        defer { server.turnOff() }
        names.name = "Annas-Laptop.fritz.box"
        let visitor = try await joinedBrowser(address)
        #expect(try await visitor.state().me.name == "Annas Laptop")
        #expect(events.joined[0].0.name == "Annas Laptop")
    }

    @Test func aVisitorCanTakeAnotherNameButNotSomeoneElses() async throws {
        let address = try await start()
        defer { server.turnOff() }
        let visitor = try await joinedBrowser(address)
        let emoji = events.joined[0].0.emoji
        events.namesInUse = ["\(emoji) Anna"]
        _ = try await visitor.send("POST", "/api/name", body: Data(#"{"name":"Anna"}"#.utf8))
        #expect(events.renamed == ["\(emoji) Anna 2"])
        #expect(try await visitor.state().me.name == "Anna 2")
    }

    // MARK: - Leaving

    @Test func aRemovedVisitorCantComeBack() async throws {
        let address = try await start()
        defer { server.turnOff() }
        let visitor = try await joinedBrowser(address)
        server.remove(events.joined[0].0)
        #expect(events.left.count == 1 && server.visitors.isEmpty)
        let answer = try await visitor.send("GET", "/api/state")
        #expect(answer.status == 401 && String(decoding: answer.data, as: UTF8.self).contains("true"))
        #expect(try await visitor.join(["link": address.linkToken]) == 403)
        let new = try await self.address()
        #expect(new.linkToken != address.linkToken)
    }

    @Test func visitorsAreStillKnownAfterTheAppWasAway() async throws {
        let address = try await start()
        defer { server.turnOff() }
        let visitor = try await joinedBrowser(address)
        server.share(text: "before", with: events.joined[0].0)
        server.suspend()
        #expect(server.visitors.isEmpty && events.left.isEmpty)
        server.resume(hostName: "🐟 Fish")
        // The new listener may still be starting.
        var state: State?
        for _ in 0..<200 where state == nil {
            state = try? await visitor.state()
            if state == nil { try await Task.sleep(for: .milliseconds(20)) }
        }
        // On the same port: an open page can't follow it to another one.
        #expect(state?.entries.map(\.text) == ["before"])
        #expect(try await self.address() == address)
        #expect(events.joined.map(\.1) == [false, true])
    }

    @Test func turningOffEndsEverySession() async throws {
        let address = try await start()
        let visitor = try await joinedBrowser(address)
        server.turnOff()
        #expect(server.status == .off && server.visitors.isEmpty && events.left.count == 1)
        // During the farewell an open page still learns why.
        let answer = try? await visitor.send("GET", "/api/state")
        #expect(answer == nil || answer?.status == 401)
        server.turnOn()
        let new = try await self.address()
        defer { server.turnOff() }
        #expect(new.linkToken != address.linkToken)
        #expect(try await browser(new).join(["link": address.linkToken]) == 403)
    }
}
