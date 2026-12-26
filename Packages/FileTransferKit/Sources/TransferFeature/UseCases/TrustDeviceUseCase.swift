import Domain
import Foundation
import Observation

/// Makes a connected device a trusted one: both people compare a code, which
/// proves that nobody sits between the two devices, and both confirm it.
@Observable
public final class TrustDeviceUseCase {
    public struct Request: Equatable {
        public let peer: Peer
        /// Nil until the devices have worked it out.
        public var code: String?
        public var isConfirmedHere = false
        public var isConfirmedThere = false
    }

    public enum Outcome: Equatable {
        case trusted
        /// Declined there, or the codes couldn't be made.
        case refused
        /// The other device didn't react: its app is too old.
        case unanswered
    }

    public private(set) var request: Request?
    @ObservationIgnored var onEnd: (Peer, Outcome) -> Void = { _, _ in }

    private let service: any NearbySessionService
    private let history: any ConnectionHistoryStore
    private let answerTimeout: Duration
    @ObservationIgnored private var timeout: Task<Void, Never>?

    init(service: any NearbySessionService, history: any ConnectionHistoryStore, answerTimeout: Duration = .seconds(6)) {
        self.service = service
        self.history = history
        self.answerTimeout = answerTimeout
    }

    /// Asks for the comparison. `peer` has to be connected.
    func start(with peer: Peer) {
        guard request == nil else { return }
        request = Request(peer: peer)
        service.compareKeys(with: peer)
        timeout = Task { [weak self, answerTimeout] in
            try? await Task.sleep(for: answerTimeout)
            guard !Task.isCancelled, let self, request?.peer == peer, request?.code == nil else { return }
            end(.unanswered)
        }
    }

    /// Both devices have the code now, whichever of them asked.
    func codeArrived(_ code: String, from peer: Peer) {
        guard request == nil || request?.peer == peer else {
            // Busy with another device.
            service.answerComparison(false, to: peer)
            return
        }
        // A second code would be a second try for someone in between.
        guard request?.code == nil else {
            service.answerComparison(false, to: peer)
            return end(.refused)
        }
        timeout?.cancel()
        // `peer` as the connection knows it, with the key the code covers.
        request = Request(peer: peer, code: code)
    }

    func confirm() {
        guard request?.code != nil, request?.isConfirmedHere == false, let peer = request?.peer else { return }
        request?.isConfirmedHere = true
        service.answerComparison(true, to: peer)
        finishIfConfirmed()
    }

    func cancel() {
        guard let peer = request?.peer else { return }
        timeout?.cancel()
        request = nil
        service.answerComparison(false, to: peer)
    }

    func answered(_ matches: Bool, by peer: Peer) {
        guard request?.peer == peer else { return }
        guard matches else { return end(.refused) }
        // An answer before there is a code can't be about this one.
        guard request?.code != nil else { return }
        request?.isConfirmedThere = true
        finishIfConfirmed()
    }

    /// Nothing can be confirmed without a connection.
    func disconnected(_ peer: Peer) {
        guard request?.peer == peer else { return }
        end(.refused)
    }

    private func finishIfConfirmed() {
        guard let request, request.isConfirmedHere, request.isConfirmedThere else { return }
        end(history.trust(request.peer) ? .trusted : .refused)
    }

    private func end(_ outcome: Outcome) {
        guard let peer = request?.peer else { return }
        timeout?.cancel()
        request = nil
        onEnd(peer, outcome)
    }
}
