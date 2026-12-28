import Domain
import Foundation
import OSLog
import UIKit

/// `UsageGate` over TelemetryDeck's ingest API.
///
/// Not over its SDK, which gives each installation an ID and adds language,
/// screen and accessibility settings to every event. This sends the event, the
/// app version, the kind of device and the hour, and the same user for everyone.
final class TelemetryDeckUsageService: UsageGate {
    typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    private static let log = Logger(subsystem: "com.qstrnd.FileTransfer", category: "Usage")
    private static let isOnKey = "ft.sharesUsage"
    private static let waitingKey = "ft.usageWaiting"
    private static let milestonesKey = "ft.usageMilestones"
    /// The app is often used without internet, so events wait. Beyond this
    /// many the oldest go.
    static let mostWaiting = 200

    private let appID: String
    private let url: URL
    private let defaults: UserDefaults
    private let version: String
    private let device: String
    private let isTest: Bool
    private let now: () -> Date
    private let transport: Transport
    private var waiting: [[String: String]] {
        didSet { defaults.set(waiting, forKey: Self.waitingKey) }
    }
    private(set) var sending: Task<Void, Never>?

    init(
        appID: String,
        namespace: String,
        version: String,
        device: String,
        isTest: Bool,
        startsOn: Bool,
        defaults: UserDefaults = .standard,
        now: @escaping () -> Date = { .now },
        transport: @escaping Transport = { try await URLSession.shared.data(for: $0) }
    ) {
        self.appID = appID
        url = URL(string: "https://nom.telemetrydeck.com/v3")!.appending(path: namespace, directoryHint: .isDirectory)
        self.version = version
        self.device = device
        self.isTest = isTest
        self.defaults = defaults
        self.now = now
        self.transport = transport
        // Settled once: a change of region later mustn't turn it on by itself.
        if defaults.object(forKey: Self.isOnKey) == nil { defaults.set(startsOn, forKey: Self.isOnKey) }
        waiting = defaults.array(forKey: Self.waitingKey) as? [[String: String]] ?? []
    }

    /// Nil without an app ID in the Info.plist (`Config/Usage.xcconfig`).
    /// Debug builds count as tests, which the dashboard keeps apart.
    convenience init?(bundle: Bundle = .main) {
        let info = bundle.infoDictionary ?? [:]
        guard let appID = info["TelemetryDeckAppID"] as? String, !appID.isEmpty,
              let namespace = info["TelemetryDeckNamespace"] as? String, !namespace.isEmpty else { return nil }
        #if DEBUG
        let isTest = true
        #else
        let isTest = false
        #endif
        #if targetEnvironment(macCatalyst)
        let device = "Mac"
        #else
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        #endif
        self.init(
            appID: appID, namespace: namespace,
            version: info["CFBundleShortVersionString"] as? String ?? "?", device: device, isTest: isTest,
            startsOn: UsageConsentPolicy.startsOn(region: Locale.current.region?.identifier)
        )
    }

    var isOn: Bool {
        get { defaults.bool(forKey: Self.isOnKey) }
        set {
            defaults.set(newValue, forKey: Self.isOnKey)
            guard !newValue else { return }
            sending?.cancel()
            waiting = []
            defaults.removeObject(forKey: Self.milestonesKey)
        }
    }

    func count(_ event: UsageEvent) {
        guard isOn else { return }
        var entry = event.details
        entry["type"] = event.name
        entry["appID"] = appID
        // The API wants a user. One for everyone tells nobody apart.
        entry["clientUser"] = "everyone"
        entry["isTestMode"] = isTest ? "true" : "false"
        entry["receivedAt"] = hour
        entry["App.version"] = version
        entry["App.device"] = device
        entry["App.isFirstTime"] = isFirst(event.milestone) ? "true" : "false"
        waiting = (waiting + [entry]).suffix(Self.mostWaiting)
        send()
    }

    /// The exact time could be matched with something else that happened then.
    private var hour: String {
        let seconds = now().timeIntervalSince1970
        return Date(timeIntervalSince1970: (seconds / 3600).rounded(.down) * 3600).formatted(.iso8601)
    }

    private func isFirst(_ milestone: String) -> Bool {
        var reached = defaults.stringArray(forKey: Self.milestonesKey) ?? []
        guard !reached.contains(milestone) else { return false }
        reached.append(milestone)
        defaults.set(reached, forKey: Self.milestonesKey)
        return true
    }

    private func send() {
        guard sending == nil else { return }
        sending = Task {
            // Ends when nothing is left, or at the first failure: the next
            // event tries again.
            while !waiting.isEmpty, !Task.isCancelled, await deliver(waiting) {}
            sending = nil
        }
    }

    private func deliver(_ batch: [[String: String]]) async -> Bool {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONEncoder().encode(batch)
        let status = (try? await transport(request)).flatMap { ($0.1 as? HTTPURLResponse)?.statusCode }
        // Turned off meanwhile: nothing of this batch is waiting anymore.
        guard !Task.isCancelled, let status else { return false }
        switch status {
        case 200..<300: break
        // It would be refused every time, and hold up the rest.
        case 400, 413, 422: Self.log.error("events refused: \(status)")
        default: return false
        }
        waiting.removeFirst(min(batch.count, waiting.count))
        return true
    }
}
