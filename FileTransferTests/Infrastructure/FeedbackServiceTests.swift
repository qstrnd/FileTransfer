@testable import FeedbackFeature
import Foundation
import os
import Testing

@MainActor
struct FeedbackServiceTests {
    private let url = URL(string: "https://example.com/feedback")!
    private let feedback = Feedback(message: "Grüße \"👋\"", appVersion: "1.0 (33)", system: "iPhone, iOS 26.1")

    private func service(answering status: Int, sent: OSAllocatedUnfairLock<URLRequest?> = .init(initialState: nil)) -> FeedbackService {
        FeedbackService(url: url) { [url] request in
            sent.withLock { $0 = request }
            return (Data(), HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
    }

    /// The names are what `infra/feedback/template.yaml` reads.
    @Test func postsTheMessageAndTheVersions() async throws {
        let sent = OSAllocatedUnfairLock<URLRequest?>(initialState: nil)
        try await service(answering: 204, sent: sent).send(feedback)
        let request = try #require(sent.withLock { $0 })
        #expect(request.httpMethod == "POST")
        #expect(request.url == url)
        let body = try JSONDecoder().decode([String: String].self, from: #require(request.httpBody))
        #expect(body == ["message": "Grüße \"👋\"", "appVersion": "1.0 (33)", "system": "iPhone, iOS 26.1"])
    }

    @Test(arguments: [200, 400, 429, 503])
    func anyOtherAnswerIsAFailure(status: Int) async {
        await #expect(throws: FeedbackError.notDelivered) { try await service(answering: status).send(feedback) }
    }

    @Test func noConnectionIsAFailure() async {
        let service = FeedbackService(url: url) { _ in throw URLError(.notConnectedToInternet) }
        await #expect(throws: FeedbackError.notDelivered) { try await service.send(feedback) }
    }
}
