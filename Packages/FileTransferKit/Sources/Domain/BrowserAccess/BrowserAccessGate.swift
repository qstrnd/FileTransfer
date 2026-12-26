import Foundation

/// What a visitor's page shows.
public nonisolated enum BrowserPageScope: String, Sendable {
    /// Only what was sent to that visitor, and what it sent, since it joined.
    case sharedOnly
    /// This device's whole transfer history as well.
    case allHistory
}

/// Where the page is, and the secrets that let someone in.
public nonisolated struct BrowserAccessAddress: Equatable, Sendable {
    public let host: String
    public let port: UInt16
    /// Typed by someone who entered the address by hand.
    public let code: String
    /// Carried by the QR code and the shared link.
    public let linkToken: String

    public init(host: String, port: UInt16, code: String, linkToken: String) {
        self.host = host
        self.port = port
        self.code = code
        self.linkToken = linkToken
    }

    /// "192.168.1.24:8080", short enough to type.
    public var display: String { "\(host):\(port)" }

    /// The token sits in the fragment, which browsers never send to a server
    /// or to other sites; the page reads it and removes it from the address.
    public var link: URL { URL(string: "http://\(display)/#\(linkToken)")! }
}

public nonisolated enum BrowserAccessStatus: Equatable, Sendable {
    case off
    case starting
    case on(BrowserAccessAddress)
    /// On, but this device isn't on Wi-Fi or a hotspot, so nobody can reach it.
    case noNetwork
    case failed

    public var isOff: Bool { self == .off }
}

/// Files a visitor is uploading right now.
public nonisolated struct BrowserUpload: Equatable, Sendable {
    public let senderName: String
    public let receivedCount: Int
    public let totalCount: Int

    public init(senderName: String, receivedCount: Int, totalCount: Int) {
        self.senderName = senderName
        self.receivedCount = receivedCount
        self.totalCount = totalCount
    }
}

/// A file a visitor finished uploading, already on this device.
public nonisolated struct BrowserUploadedFile: Equatable, Sendable {
    public let url: URL
    public let name: String

    public init(url: URL, name: String) {
        self.url = url
        self.name = name
    }
}

/// The local web page other devices open in a browser, and the visitors on it.
@MainActor
public protocol BrowserAccessGate: AnyObject {
    var events: (any BrowserAccessEvents)? { get set }
    var status: BrowserAccessStatus { get }
    /// Visitors whose page is open now, in the order they joined.
    var visitors: [BrowserVisitor] { get }
    var upload: BrowserUpload? { get }
    var scope: BrowserPageScope { get set }
    /// Keeps an unused page from closing on its own: while its code is on
    /// screen, or when it's meant to be always on.
    var staysOnUnused: Bool { get set }

    func turnOn()
    /// Closes the page for everyone and forgets all visitors.
    func turnOff()
    /// Ends one visitor's access. The link and code change, so it can't return.
    func remove(_ visitor: BrowserVisitor)
    /// Gives the visitor using `name` another one: a nearby device has it.
    func yieldName(_ name: String)
    /// This device moved to another network, or lost it.
    func refreshAddress()

    /// The app is in the foreground under this name; the page can be reached.
    func resume(hostName: String)
    /// The app is going away. Visitors stay known and come back by themselves.
    func suspend()

    func share(text: String, with visitor: BrowserVisitor)
    /// Puts `files` on the visitor's page as one entry. Returns one progress
    /// per file; cancelling any of them withdraws the entry.
    func share(
        _ files: [BrowserUploadedFile], asPhotos: Bool, with visitor: BrowserVisitor,
        onCompleted: @escaping @MainActor (Result<Void, TransferSendError>) -> Void
    ) -> [Progress]
}

extension BrowserAccessGate {
    public func visitor(for peer: Peer) -> BrowserVisitor? {
        visitors.first { $0.peer == peer }
    }
}

@MainActor
public protocol BrowserAccessEvents: AnyObject {
    /// Names in use on this screen, which a visitor can't take.
    var namesInUse: Set<String> { get }
    /// - Parameter isReturning: it was here before and its page reconnected.
    func visitorJoined(_ visitor: BrowserVisitor, isReturning: Bool)
    func visitorLeft(_ visitor: BrowserVisitor)
    func visitorRenamed(from old: BrowserVisitor, to new: BrowserVisitor)
    func visitorSent(text: String, from visitor: BrowserVisitor)
    /// All files of one upload, once the last of them has arrived.
    func visitorSent(_ files: [BrowserUploadedFile], asPhotos: Bool, from visitor: BrowserVisitor)
}
