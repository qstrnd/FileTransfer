import Foundation

/// Posts feedback to the service that emails it to the developer
/// (`infra/feedback/template.yaml`).
public final class FeedbackService: FeedbackGate {
    public typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    private struct Body: Encodable {
        let message: String
        let appVersion: String
        let system: String
    }

    private let url: URL
    private let transport: Transport

    public init(
        url: URL = URL(string: "https://tofhnvquok.execute-api.eu-central-1.amazonaws.com/feedback")!,
        transport: @escaping Transport = { try await URLSession.shared.data(for: $0) }
    ) {
        self.url = url
        self.transport = transport
    }

    public func send(_ feedback: Feedback) async throws {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(
            Body(message: feedback.message, appVersion: feedback.appVersion, system: feedback.system)
        )
        guard let (_, response) = try? await transport(request),
              (response as? HTTPURLResponse)?.statusCode == 204 else { throw FeedbackError.notDelivered }
    }
}
