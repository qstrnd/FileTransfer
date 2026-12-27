@testable import Domain
import Foundation
@testable import Storage
import Testing
@testable import TransferFeature

@MainActor
struct TrustDeviceUseCaseTests {
    private final class Service: NearbySessionService {
        weak var delegate: (any NearbySessionServiceDelegate)?
        var asked: [Peer] = []
        var answers: [Bool] = []
        func start(displayName: String) {}
        func stop() {}
        func connect(to peer: Peer, isReconnect: Bool) {}
        func disconnect(from peer: Peer) {}
        func acceptInvitation(from peer: Peer) {}
        func declineInvitation(from peer: Peer) {}
        func forget(_ peer: Peer) {}
        func refreshDiscovery() {}
        func send(text: String, to peer: Peer) {}
        func compareKeys(with peer: Peer) { asked.append(peer) }
        func answerComparison(_ matches: Bool, to peer: Peer) { answers.append(matches) }
    }

    private let fox = Peer(displayName: "🦊 Fox", deviceID: UUID(), keyFingerprint: "key")
    private let owl = Peer(displayName: "🦉 Owl", deviceID: UUID(), keyFingerprint: "owl")
    private let service = Service()
    private let history = InMemoryConnectionHistoryStore()

    private final class Outcomes { var all: [TrustDeviceUseCase.Outcome] = [] }
    private let outcomes = Outcomes()

    private func makeUseCase(timeout: Duration = .seconds(600)) -> TrustDeviceUseCase {
        history.record(peer: fox)
        let useCase = TrustDeviceUseCase(service: service, history: history, answerTimeout: timeout)
        useCase.onEnd = { [outcomes] in outcomes.all.append($1) }
        return useCase
    }

    @Test func trusted_onceBothConfirm() {
        let useCase = makeUseCase()
        useCase.start(with: fox)
        useCase.confirm()   // No code yet: nothing to confirm.
        #expect(service.asked == [fox] && service.answers.isEmpty)
        useCase.codeArrived("123456", from: fox)
        useCase.confirm()
        #expect(service.answers == [true] && !history.isTrusted(fox.deviceID) && useCase.request?.isConfirmedHere == true)
        useCase.answered(true, by: fox)
        #expect(outcomes.all == [.trusted] && history.isTrusted(fox.deviceID) && useCase.request == nil)
    }

    @Test func theAskedDevice_isTheSame_inTheOtherOrder() {
        let useCase = makeUseCase()
        useCase.codeArrived("123456", from: fox)
        useCase.answered(true, by: fox)
        #expect(!history.isTrusted(fox.deviceID))
        useCase.confirm()
        #expect(outcomes.all == [.trusted] && history.isTrusted(fox.deviceID))
    }

    @Test func declinedThere_orDisconnected_isNotTrusted() {
        for ends in [{ (u: TrustDeviceUseCase) in u.answered(false, by: fox) }, { $0.disconnected(fox) }] {
            let useCase = makeUseCase()
            useCase.codeArrived("123456", from: fox)
            useCase.confirm()
            ends(useCase)
            #expect(outcomes.all.last == .refused && useCase.request == nil && !history.isTrusted(fox.deviceID))
        }
    }

    @Test func cancelling_tellsTheOther() {
        let useCase = makeUseCase()
        useCase.codeArrived("123456", from: fox)
        useCase.cancel()
        #expect(service.answers == [false] && useCase.request == nil && outcomes.all.isEmpty)
    }

    @Test func aSecondCode_endsIt() {
        let useCase = makeUseCase()
        useCase.codeArrived("123456", from: fox)
        useCase.confirm()
        useCase.codeArrived("654321", from: fox)
        #expect(outcomes.all == [.refused] && service.answers == [true, false] && !history.isTrusted(fox.deviceID))
    }

    @Test func anotherDevice_isTurnedAwayMeanwhile() {
        let useCase = makeUseCase()
        useCase.codeArrived("123456", from: fox)
        useCase.codeArrived("654321", from: owl)
        useCase.answered(true, by: owl)
        #expect(service.answers == [false] && useCase.request?.peer == fox && useCase.request?.isConfirmedThere == false)
    }

    @Test func anAnswerBeforeTheCode_countsForNothing() {
        let useCase = makeUseCase()
        useCase.start(with: fox)
        useCase.answered(true, by: fox)
        useCase.codeArrived("123456", from: fox)
        useCase.confirm()
        #expect(!history.isTrusted(fox.deviceID))
    }

    @Test func anOldApp_neverAnswers() async {
        let useCase = makeUseCase(timeout: .milliseconds(1))
        await confirmation { ended in
            let done = AsyncStream<Void>.makeStream()
            useCase.onEnd = { [outcomes] in outcomes.all.append($1); ended(); done.continuation.finish() }
            useCase.start(with: fox)
            for await _ in done.stream {}
        }
        #expect(outcomes.all == [.unanswered])
    }
}
