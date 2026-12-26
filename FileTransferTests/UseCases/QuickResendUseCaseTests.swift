@testable import Domain
@testable import FileTransfer
import Foundation
@testable import Storage
import Testing
@testable import TransferFeature

@MainActor
struct QuickResendUseCaseTests {

    private let foxID = UUID()
    private var fox: Peer { Peer(displayName: "🦊 Fox", deviceID: foxID) }

    // MARK: - Policy

    @Test func noRecord_noRecipient() {
        #expect(QuickResendPolicy.step(for: nil, discovered: [fox], states: [:]) == .noRecipient)
    }

    @Test func recordNotDiscovered_notNearby() {
        let record = ConnectionRecord(deviceID: foxID, displayName: "🦊 Fox", lastConnected: .now, lastSent: .now)
        #expect(QuickResendPolicy.step(for: record, discovered: [], states: [:]) == .notNearby(displayName: "🦊 Fox"))
    }

    @Test func stepFollowsConnectionState() {
        let record = ConnectionRecord(deviceID: foxID, displayName: "🦊 Fox", lastConnected: .now, lastSent: .now)
        let step = { (state: PeerConnectionState?) in
            QuickResendPolicy.step(for: record, discovered: [fox], states: state.map { [fox: $0] } ?? [:])
        }
        #expect(step(nil) == .connect(fox))
        #expect(step(.idle) == .connect(fox))
        #expect(step(.rejected) == .connect(fox))
        #expect(step(.connecting) == .waitForConnection(fox))
        #expect(step(.connected) == .ready(fox))
    }

    @Test func renamedDevice_isFoundByDeviceID() {
        let record = ConnectionRecord(deviceID: foxID, displayName: "🦊 Old Name", lastConnected: .now, lastSent: .now)
        let renamed = Peer(displayName: "🦊 New Name", deviceID: foxID)
        let other = Peer(displayName: "🦊 Old Name", deviceID: UUID())
        #expect(QuickResendPolicy.nearbyPeer(for: record, among: [other, renamed])?.displayName == "🦊 New Name")
    }

    // MARK: - Use case

    @Test func recordSend_updatesLastRecipient() {
        let useCase = QuickResendUseCase(history: InMemoryConnectionHistoryStore())
        #expect(useCase.lastRecipient == nil)
        useCase.recordSend(to: [fox])
        #expect(useCase.lastRecipient?.deviceID == foxID)
    }

    @Test func lastRecipient_isLoadedFromHistory() {
        let history = InMemoryConnectionHistoryStore()
        history.recordSend(to: [fox])
        #expect(QuickResendUseCase(history: history).lastRecipient?.deviceID == foxID)
    }

    @Test func connect_thenSucceeded_isReady() {
        let useCase = QuickResendUseCase(history: InMemoryConnectionHistoryStore())
        useCase.recordSend(to: [fox])
        #expect(useCase.begin(discovered: [fox], states: [:]) == .connect(fox))
        #expect(useCase.awaitingPeer == fox)
        #expect(useCase.connectionSucceeded(Peer(displayName: "🐻 Bear", deviceID: UUID())) == false)
        #expect(useCase.connectionSucceeded(fox) == true)
        #expect(useCase.awaitingPeer == nil)
        // Reported once only.
        #expect(useCase.connectionSucceeded(fox) == false)
    }

    @Test func failedConnection_stopsWaiting() {
        let useCase = QuickResendUseCase(history: InMemoryConnectionHistoryStore())
        useCase.recordSend(to: [fox])
        _ = useCase.begin(discovered: [fox], states: [:])
        useCase.connectionFailed(fox)
        #expect(useCase.awaitingPeer == nil)
        #expect(useCase.connectionSucceeded(fox) == false)
    }

    @Test func alreadyConnected_doesNotWait() {
        let useCase = QuickResendUseCase(history: InMemoryConnectionHistoryStore())
        useCase.recordSend(to: [fox])
        #expect(useCase.begin(discovered: [fox], states: [fox: .connected]) == .ready(fox))
        #expect(useCase.awaitingPeer == nil)
    }
}
