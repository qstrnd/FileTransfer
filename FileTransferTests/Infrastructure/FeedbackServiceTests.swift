@testable import FeedbackFeature
import Foundation
import ImageIO
import os
import Testing
import UIKit

@MainActor
struct FeedbackServiceTests {
    private let url = URL(string: "https://example.com/feedback")!
    private let feedback = Feedback(message: "Grüße \"👋\"", screenshots: [Data([1, 2])], appVersion: "1.0 (33)", system: "iPhone, iOS 26.1")
    private let defaults: UserDefaults
    private let folder = URL.temporaryDirectory.appending(path: "Feedback-\(UUID().uuidString)")

    init() throws {
        defaults = try #require(UserDefaults(suiteName: "FeedbackServiceTests-\(UUID().uuidString)"))
    }

    private struct Sent: Decodable {
        let message: String, screenshots: [Data], appVersion: String, system: String, sender: String
    }

    private func service(_ status: Int, _ reply: String = "", sent: OSAllocatedUnfairLock<[URLRequest]> = .init(initialState: [])) -> FeedbackService {
        FeedbackService(url: url, defaults: defaults) { [url] request in
            sent.withLock { $0.append(request) }
            return (Data(reply.utf8), HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
    }

    /// The names are what `infra/feedback/template.yaml` reads.
    @Test func postsTheMessageAndTheVersions() async throws {
        let sent = OSAllocatedUnfairLock<[URLRequest]>(initialState: [])
        let service = service(200, #"{"wait": 86400}"#, sent: sent)
        #expect(try await service.send(feedback) == 86400)
        _ = try await service.send(feedback)
        let requests = sent.withLock { $0 }
        #expect(requests[0].httpMethod == "POST" && requests[0].url == url)
        let bodies = try requests.map { try JSONDecoder().decode(Sent.self, from: #require($0.httpBody)) }
        #expect(bodies[0].message == feedback.message && bodies[0].screenshots == feedback.screenshots)
        #expect(bodies[0].appVersion == "1.0 (33)" && bodies[0].system == "iPhone, iOS 26.1")
        // The service tells by it who has to wait, and takes 16 characters or more.
        #expect(bodies[0].sender == bodies[1].sender && bodies[0].sender.count >= 16)
    }

    @Test(arguments: [
        (429, #"{"reason": "recent", "wait": 60}"#, FeedbackError.tooSoon(wait: 60)),
        (429, #"{"reason": "busy"}"#, .full),
        // What the gateway itself says when there are too many requests.
        (429, #"{"message": "Too Many Requests"}"#, .full),
        (400, "{}", .notDelivered), (500, "", .notDelivered), (503, "", .notDelivered),
    ])
    func saysWhyItWasRefused(status: Int, reply: String, error: FeedbackError) async {
        await #expect(throws: error) { try await service(status, reply).send(feedback) }
    }

    @Test func noConnectionIsAFailure() async {
        let service = FeedbackService(url: url, defaults: defaults) { _ in throw URLError(.notConnectedToInternet) }
        await #expect(throws: FeedbackError.notDelivered) { try await service.send(feedback) }
    }

    @Test func keepsTheDraft() {
        let store = FeedbackDraftService(defaults: defaults, folder: folder)
        #expect(store.load() == FeedbackDraft())
        let draft = FeedbackDraft(message: "Hi", screenshots: [Data([1]), Data([2])], sendsAgainAt: Date(timeIntervalSince1970: 5))
        store.save(draft)
        #expect(FeedbackDraftService(defaults: defaults, folder: folder).load() == draft)
        store.save(FeedbackDraft())
        #expect(store.load() == FeedbackDraft())
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    /// Noise is the worst case for a JPEG.
    @Test func makesEvenTheWorstPictureSmall() async throws {
        var random = SystemRandomNumberGenerator()
        let side = 1500
        let noise = Data((0..<side * side * 4).map { _ in UInt8.random(in: 0...255, using: &random) })
        let provider = try #require(CGDataProvider(data: noise as CFData))
        let image = try #require(CGImage(
            width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        ))
        let png = try #require(UIImage(cgImage: image).pngData())
        let small = try #require(await ScreenshotService().prepared(png))
        #expect(small.count <= ScreenshotService.byteLimit)
        #expect(small.starts(with: [0xFF, 0xD8, 0xFF]))
        // Five of them, as text, have to fit into the 6 MB the service can read.
        #expect(ScreenshotService.byteLimit * 5 <= 4_200_000)
    }

    @Test func refusesWhatIsNoPicture() async {
        #expect(await ScreenshotService().prepared(Data("hello".utf8)) == nil)
    }
}
