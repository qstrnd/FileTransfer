import CoreUtilities
import Foundation
import Network

/// One request from a browser, as the server sees it.
public nonisolated struct HTTPServerRequest: Sendable {
    public let method: String
    public let path: String
    public let query: [String: String]
    public let headers: [String: String]
    public let contentLength: Int64
    /// The device asking, as an IP address.
    public let sender: String?

    public init(head: HTTPRequestHead, sender: String? = nil) {
        self.sender = sender
        method = head.method
        let url = URLComponents(string: head.path)
        path = url?.path ?? ""
        query = Dictionary((url?.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { $1 })
        headers = head.headers
        contentLength = head.contentLength ?? 0
    }

    public func cookie(_ name: String) -> String? {
        headers["cookie"]?.split(separator: ";").lazy
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { $0.hasPrefix(name + "=") }
            .map { String($0.dropFirst(name.count + 1)) }
    }
}

public nonisolated struct HTTPServerResponse: Sendable {
    public enum Body: Sendable {
        case data(Data)
        case file(URL, range: Range<Int64>)
        case zip(StoredZip)
    }

    public var status = 200
    public var headers: [(String, String)] = []
    public var body: Body = .data(Data())

    public init(status: Int = 200, headers: [(String, String)] = [], body: Body = .data(Data())) {
        self.status = status
        self.headers = headers
        self.body = body
    }

    public static func status(_ status: Int) -> HTTPServerResponse { HTTPServerResponse(status: status) }

    public static func json(_ value: some Encodable, status: Int = 200) -> HTTPServerResponse {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        return HTTPServerResponse(status: status, headers: [("Content-Type", "application/json; charset=utf-8")],
                               body: .data((try? encoder.encode(value)) ?? Data("{}".utf8)))
    }

    private static let reasons = [
        200: "OK", 204: "No Content", 206: "Partial Content", 400: "Bad Request", 401: "Unauthorized",
        403: "Forbidden", 404: "Not Found", 411: "Length Required", 413: "Content Too Large",
        416: "Range Not Satisfiable", 429: "Too Many Requests", 500: "Internal Server Error",
        503: "Service Unavailable",
    ]

    public var contentLength: Int64 {
        switch body {
        case .data(let data): Int64(data.count)
        case .file(_, let range): range.upperBound - range.lowerBound
        case .zip(let zip): zip.size
        }
    }

    public var head: Data {
        var lines = ["HTTP/1.1 \(status) \(Self.reasons[status] ?? "OK")", "Content-Length: \(contentLength)", "Connection: close"]
        let fixed = [
            ("Cache-Control", "no-store"),
            ("X-Content-Type-Options", "nosniff"),
            ("Referrer-Policy", "no-referrer"),
            // Only this server's own script and styles run, so nothing in a
            // message or a file name can become code.
            ("Content-Security-Policy", "default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self' data:; connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'"),
        ]
        let named = Set(headers.map { $0.0 })
        lines += (headers + fixed.filter { !named.contains($0.0) }).map { "\($0.0): \($0.1)" }
        return Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
    }
}

/// What the server wants done with a request once its head has arrived.
public nonisolated enum BrowserAnswer: Sendable {
    case respond(HTTPServerResponse)
    /// Read a small body into memory, then ask again with it.
    case readBody(limit: Int64, @MainActor @Sendable (Data) async -> HTTPServerResponse)
    /// Stream the body into this file. The closure learns whether it all arrived.
    case saveBody(URL, @MainActor @Sendable (Bool) async -> HTTPServerResponse)
}

/// Serves one connection: reads one request, asks the server for an answer,
/// and streams bodies in either direction without holding them in memory.
public nonisolated final class HTTPServerConnection: @unchecked Sendable {
    public typealias Router = @MainActor @Sendable (HTTPServerRequest) async -> BrowserAnswer

    private static let maxHead = 16 * 1024
    private static let chunk = 256 * 1024
    /// A connection on which nothing moves for this long is dropped. Longer
    /// than the page's long poll.
    private static let idleTimeout: TimeInterval = 60

    private struct Dropped: Error {}

    private let connection: NWConnection
    private let queue = DispatchQueue(label: "http-server-connection")
    /// Confined to `queue`.
    private var idleTimer: DispatchSourceTimer?

    public init(_ connection: NWConnection) { self.connection = connection }

    /// Returns when the connection is finished, however it ended.
    @concurrent
    public func serve(_ route: Router) async {
        connection.start(queue: queue)
        touch()
        defer { cancel() }
        do {
            guard let (request, rest) = try await readRequest() else {
                try await send(HTTPServerResponse.status(400))
                return
            }
            let response: HTTPServerResponse
            switch await route(request) {
            case .respond(let ready):
                response = ready
            case .readBody(let limit, let then):
                guard request.contentLength <= limit else { response = .status(413); break }
                var body = rest.prefix(Int(request.contentLength))
                while body.count < request.contentLength {
                    body.append(try await receive().prefix(Int(request.contentLength) - body.count))
                }
                response = await then(Data(body))
            case .saveBody(let url, let then):
                let saved = await save(request.contentLength, startingWith: rest, to: url)
                response = await then(saved)
            }
            try await send(response)
        } catch {
            // The browser went away; there's nobody left to answer.
        }
    }

    public func cancel() {
        queue.async { [self] in
            idleTimer?.cancel()
            idleTimer = nil
            connection.cancel()
        }
    }

    // MARK: - Reading

    private func readRequest() async throws -> (HTTPServerRequest, Data)? {
        var buffer = Data()
        while true {
            if let end = HTTPRequestHead.headTerminatorRange(in: buffer) {
                guard let head = HTTPRequestHead(parsing: buffer.subdata(in: buffer.startIndex..<end.lowerBound)),
                      head.headers["transfer-encoding"] == nil else { return nil }
                return (HTTPServerRequest(head: head, sender: sender), buffer.subdata(in: end.upperBound..<buffer.endIndex))
            }
            guard buffer.count <= Self.maxHead else { return nil }
            buffer.append(try await receive())
        }
    }

    private func save(_ length: Int64, startingWith rest: Data, to url: URL) async -> Bool {
        FileManager.default.createFile(atPath: url.path(percentEncoded: false), contents: nil)
        do {
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            var received: Int64 = 0
            var data = rest
            while true {
                let usable = data.prefix(Int(min(Int64(data.count), length - received)))
                try handle.write(contentsOf: usable)
                received += Int64(usable.count)
                if received >= length { return true }
                data = try await receive()
            }
        } catch {
            try? FileManager.default.removeItem(at: url)
            return false
        }
    }

    private func receive() async throws -> Data {
        let data: Data = try await withCheckedThrowingContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: Self.chunk) { data, _, _, _ in
                // Nothing received means an error or the end of the stream.
                if let data, !data.isEmpty { continuation.resume(returning: data) } else { continuation.resume(throwing: Dropped()) }
            }
        }
        touch()
        return data
    }

    /// The other end's IP address.
    private var sender: String? {
        guard case .hostPort(let host, _) = connection.endpoint else { return nil }
        switch host {
        case .ipv4(let address): return "\(address)"
        case .ipv6(let address): return address.asIPv4.map { "\($0)" } ?? "\(address)"
        default: return nil
        }
    }

    // MARK: - Writing

    private func send(_ response: HTTPServerResponse) async throws {
        try await send(response.head)
        switch response.body {
        case .data(let data):
            if !data.isEmpty { try await send(data) }
        case .file(let url, let range):
            try await send(url, range)
        case .zip(let zip):
            for part in zip.parts {
                switch part {
                case .data(let data): try await send(data)
                case .file(let url, let size): try await send(url, 0..<size)
                }
            }
        }
        // Closes the stream properly, so the browser knows it got everything.
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            })
        }
    }

    private func send(_ url: URL, _ range: Range<Int64>) async throws {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        try handle.seek(toOffset: UInt64(range.lowerBound))
        var left = range.upperBound - range.lowerBound
        while left > 0 {
            guard let data = try handle.read(upToCount: Int(min(left, Int64(Self.chunk)))), !data.isEmpty else { throw Dropped() }
            try await send(data)
            left -= Int64(data.count)
        }
    }

    private func send(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            })
        }
        touch()
    }

    private func touch() {
        queue.async { [self] in
            idleTimer?.cancel()
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + Self.idleTimeout)
            timer.setEventHandler { [connection] in connection.cancel() }
            timer.resume()
            idleTimer = timer
        }
    }
}
