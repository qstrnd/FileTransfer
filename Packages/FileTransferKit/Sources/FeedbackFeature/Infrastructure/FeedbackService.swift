import Foundation

/// Posts feedback to the service that emails it to the developer
/// (`infra/feedback/template.yaml`).
public final class FeedbackService: FeedbackGate {
    public typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    private struct Body: Encodable {
        let message: String
        let screenshots: [Data]
        let appVersion: String
        let system: String
        let sender: String
    }

    private struct Reply: Decodable {
        var reason: String?
        var wait: TimeInterval?
    }

    private let url: URL
    private let defaults: UserDefaults
    private let transport: Transport

    public init(
        url: URL = URL(string: "https://tofhnvquok.execute-api.eu-central-1.amazonaws.com/feedback")!,
        defaults: UserDefaults = .standard,
        transport: @escaping Transport = { try await URLSession.shared.data(for: $0) }
    ) {
        self.url = url
        self.defaults = defaults
        self.transport = transport
    }

    public func send(_ feedback: Feedback) async throws(FeedbackError) -> TimeInterval {
        // Screenshots can take a while on a slow connection.
        var request = URLRequest(url: url, timeoutInterval: 60)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONEncoder().encode(Body(
            message: feedback.message, screenshots: feedback.screenshots,
            appVersion: feedback.appVersion, system: feedback.system, sender: sender
        ))
        guard let (data, response) = try? await transport(request) else { throw .notDelivered }
        let reply = (try? JSONDecoder().decode(Reply.self, from: data)) ?? Reply()
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: return reply.wait ?? FeedbackDraft.pause
        case 429 where reply.reason == "recent": throw .tooSoon(wait: reply.wait ?? FeedbackDraft.pause)
        case 429: throw .full
        default: throw .notDelivered
        }
    }

    /// A random name for this app, used for nothing but the wait between two
    /// messages. The service keeps only a scrambled form of it.
    private var sender: String {
        if let known = defaults.string(forKey: "feedbackSender") { return known }
        let new = UUID().uuidString
        defaults.set(new, forKey: "feedbackSender")
        return new
    }
}
