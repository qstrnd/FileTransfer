@testable import CoreNetworking
import CryptoKit
@testable import DataExchange
@testable import Domain
@testable import FileTransfer
import Foundation
import Network
import Testing
@testable import TransferFeature

/// Real QUIC connections between two services over loopback. Only Bonjour is
/// left out: each is told where the other one listens.
@MainActor
@Suite(.serialized)
struct NetworkNearbyServiceTests {

    @MainActor
    private final class Device: NearbySessionServiceDelegate {
        let id: UUID
        let name: String
        let certificate: DeviceCertificate
        let tokens = UploadTokenAuthorizer()
        let service: NetworkNearbyService
        private(set) var screenStaysOn = false
        /// What the app would hear, in order.
        var events: [String] = []
        var peers: [Peer] = []
        var received: [(name: String?, data: Data)] = []
        var acceptsAll = false

        @MainActor private final class Screen { var onChange: (Bool) -> Void = { _ in } }

        init(_ name: String, id: UUID = UUID(), certificate: DeviceCertificate? = nil, timeout: Duration = .seconds(30)) {
            self.id = id
            self.name = name
            self.certificate = certificate ?? DeviceCertificate(key: P256.Signing.PrivateKey(), name: "Test")!
            let screen = Screen()
            service = NetworkNearbyService(
                certificate: self.certificate, uploadAuthorizer: tokens, usesBonjour: false, requestTimeout: timeout,
                keepScreenOn: { screen.onChange($0) })
            screen.onChange = { [weak self] in self?.screenStaysOn = $0 }
            service.delegate = self
            service.start(displayName: name, deviceID: id)
        }

        var peer: Peer { Peer(displayName: name, deviceID: id) }

        func finds(_ other: Device, instance: String = "a") async {
            #expect(await NetworkNearbyServiceTests.wait { other.service.port != nil })
            service.devicesFound([.init(
                deviceID: other.id, name: other.name, instance: instance,
                endpoint: .hostPort(host: "127.0.0.1", port: other.service.port ?? 1))])
        }

        private func log(_ event: String, _ peer: Peer) { events.append("\(event) \(peer.displayName)"); peers.append(peer) }
        func didDiscover(peer: Peer) { log("found", peer) }
        func didLose(peer: Peer) { log("lost", peer) }
        func didConnect(peer: Peer) { log("connected", peer) }
        func didDisconnect(peer: Peer) { log("disconnected", peer) }
        var goodbyes: [Peer] = []
        func didSayGoodbye(peer: Peer) { goodbyes.append(peer) }
        func didReceiveInvitation(from peer: Peer) { log("asked", peer); if acceptsAll { service.acceptInvitation(from: peer) } }
        func didReceiveReconnectInvitation(from peer: Peer) { log("reconnects", peer); if acceptsAll { service.acceptInvitation(from: peer) } }
        func didCancelInvitation(from peer: Peer) { log("cancelled", peer) }
        func didFindDifferentKey(for peer: Peer) { log("wrong key", peer) }
        var codes: [String] = []
        func didCompareKeys(with peer: Peer, code: String) { codes.append(code); log("code", peer) }
        func didAnswerComparison(_ matches: Bool, from peer: Peer) { log(matches ? "same code" : "other code", peer) }
        func didReceive(message: TransferMessage) { events.append("text \(message.text) from \(message.senderName)") }
        func didReceivePing(from peer: Peer) { service.sendPong(to: peer) }
        func didReceivePong(from peer: Peer) { log("pong", peer) }
        func didAbandonTransfer(transferID: String, from peer: Peer) { log("abandoned", peer) }
        var reports: [Int64] = []
        func didReportReceived(_ bytes: Int64, ofItem itemKey: String, from peer: Peer) { if itemKey == "t/0/r" { reports.append(bytes) } }
        func didStartReceivingFile(transferID: String, totalCount: Int, from peer: Peer) { log("starting \(totalCount)", peer) }
        func didReceiveFile(transferID: String, index: Int, totalCount: Int, at url: URL, name: String, from peer: Peer) {
            received.append((name, (try? Data(contentsOf: url)) ?? Data()))
            try? FileManager.default.removeItem(at: url)
        }
        func didReceiveMediaItem(
            transferID: String, index: Int, totalCount: Int, at url: URL, kind: MediaFileKind, fileName: String?, from peer: Peer
        ) {
            received.append(("\(fileName ?? "-") \(kind.rawValue)", (try? Data(contentsOf: url)) ?? Data()))
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Counts polls, not time, so a busy machine only makes it slower.
    fileprivate static func wait(polls: Int = 1500, _ condition: () -> Bool) async -> Bool {
        for _ in 0..<polls {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }

    private func connectedPair() async -> (fox: Device, owl: Device) {
        let fox = Device("🦊 Fox"), owl = Device("🦉 Owl")
        owl.acceptsAll = true
        await fox.finds(owl)
        fox.service.connect(to: owl.peer, isReconnect: false)
        #expect(await Self.wait { fox.events.contains("connected 🦉 Owl") && owl.events.contains("connected 🦊 Fox") })
        return (fox, owl)
    }

    private func file(_ data: Data) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).bin")
        try data.write(to: url)
        return url
    }

    // MARK: - Connecting

    @Test func acceptingConnectsBoth_andEachLearnsTheOthersKey() async {
        let (fox, owl) = await connectedPair()
        defer { fox.service.stop(); owl.service.stop() }
        #expect(fox.events == ["found 🦉 Owl", "connected 🦉 Owl"])
        #expect(owl.events == ["asked 🦊 Fox", "connected 🦊 Fox"])
        #expect(fox.peers.last?.keyFingerprint == owl.certificate.fingerprint)
        #expect(owl.peers.last?.keyFingerprint == fox.certificate.fingerprint)
        // Each can now upload to the other.
        #expect(await Self.wait { fox.tokens.outboundPass(for: owl.id) != nil && owl.tokens.outboundPass(for: fox.id) != nil })
        #expect(owl.tokens.isAuthorized(token: fox.tokens.outboundPass(for: owl.id)?.token, from: fox.id))
    }

    @Test func disconnectingIsHeardAsAGoodbye() async {
        let (fox, owl) = await connectedPair()
        defer { fox.service.stop(); owl.service.stop() }
        fox.service.disconnect(from: owl.peer)
        #expect(await Self.wait { owl.events.last == "disconnected 🦊 Fox" })
        #expect(owl.goodbyes == [fox.peer])
        #expect(fox.goodbyes.isEmpty)
    }

    /// The screen forgets its devices when the app leaves, but during a
    /// transfer the connections stay.
    @Test func startingAgainWhileConnected_findsAndConnectsAtOnce() async {
        let (fox, owl) = await connectedPair()
        defer { fox.service.stop(); owl.service.stop() }
        fox.events = []; owl.events = []
        fox.service.start(displayName: fox.name, deviceID: fox.id)
        #expect(fox.events == ["found 🦉 Owl"])
        fox.service.connect(to: owl.peer, isReconnect: true)
        #expect(await Self.wait { fox.events.last == "connected 🦉 Owl" })
        #expect(owl.events.isEmpty, "the other side notices nothing")
    }

    @Test func decliningTellsTheOneWhoAsked() async {
        let fox = Device("🦊 Fox"), owl = Device("🦉 Owl")
        defer { fox.service.stop(); owl.service.stop() }
        await fox.finds(owl)
        fox.service.connect(to: owl.peer, isReconnect: false)
        #expect(await Self.wait { owl.events == ["asked 🦊 Fox"] })
        owl.service.declineInvitation(from: fox.peer)
        #expect(await Self.wait { fox.events.last == "disconnected 🦉 Owl" })
        #expect(owl.events == ["asked 🦊 Fox"])
    }

    @Test func aWithdrawnRequestClosesThePrompt_andCanBeRepeated() async {
        let fox = Device("🦊 Fox"), owl = Device("🦉 Owl")
        defer { fox.service.stop(); owl.service.stop() }
        await fox.finds(owl)
        fox.service.connect(to: owl.peer, isReconnect: false)
        #expect(await Self.wait { owl.events == ["asked 🦊 Fox"] })
        fox.service.cancelConnection(to: owl.peer)
        #expect(await Self.wait { owl.events.last == "cancelled 🦊 Fox" })
        #expect(fox.events == ["found 🦉 Owl"])

        fox.service.connect(to: owl.peer, isReconnect: false)
        #expect(await Self.wait { owl.events.last == "asked 🦊 Fox" })
        owl.service.acceptInvitation(from: fox.peer)
        #expect(await Self.wait { fox.events.last == "connected 🦉 Owl" })
    }

    @Test func aRequestNobodyAnswersRunsOut() async {
        let fox = Device("🦊 Fox", timeout: .milliseconds(800)), owl = Device("🦉 Owl")
        defer { fox.service.stop(); owl.service.stop() }
        await fox.finds(owl)
        fox.service.connect(to: owl.peer, isReconnect: false)
        #expect(await Self.wait { fox.events.last == "disconnected 🦉 Owl" })
    }

    @Test func acceptingAfterTheyLeftReportsIt() async {
        let owl = Device("🦉 Owl")
        defer { owl.service.stop() }
        owl.service.acceptInvitation(from: Peer(displayName: "🦊 Fox", deviceID: UUID()))
        #expect(await Self.wait { owl.events == ["disconnected 🦊 Fox"] })
    }

    @Test func bothAskingAtOnceEndsInOneConnection() async {
        for _ in 0..<5 {
            let fox = Device("🦊 Fox"), owl = Device("🦉 Owl")
            await fox.finds(owl)
            await owl.finds(fox)
            fox.service.connect(to: owl.peer, isReconnect: false)
            owl.service.connect(to: fox.peer, isReconnect: false)
            // Whoever sees a request while asking doesn't get a second prompt;
            // one that arrived first is answered like any other.
            #expect(await Self.wait {
                for device in [fox, owl] where device.events.last?.hasPrefix("asked") == true {
                    device.service.acceptInvitation(from: (device === fox ? owl : fox).peer)
                }
                return fox.events.contains("connected 🦉 Owl") && owl.events.contains("connected 🦊 Fox")
            })
            fox.service.send(text: "hi", to: owl.peer)
            #expect(await Self.wait { owl.events.last == "text hi from 🦊 Fox" })
            #expect(!fox.events.contains { $0.hasPrefix("disconnected") } && !owl.events.contains { $0.hasPrefix("disconnected") })
            fox.service.stop()
            owl.service.stop()
        }
    }

    // MARK: - Identity

    @Test func aReconnectInsistsOnTheKnownKey() async {
        let fox = Device("🦊 Fox"), impostor = Device("🦉 Owl")
        defer { fox.service.stop(); impostor.service.stop() }
        impostor.acceptsAll = true
        await fox.finds(impostor)
        let expected = Peer(displayName: "🦉 Owl", deviceID: impostor.id, keyFingerprint: "the real owl's key")
        fox.service.connect(to: expected, isReconnect: true)
        #expect(await Self.wait { fox.events.last == "disconnected 🦉 Owl" })
        #expect(fox.events == ["found 🦉 Owl", "wrong key 🦉 Owl", "disconnected 🦉 Owl"])
        fox.service.send(text: "secret", to: expected)
        #expect(await Self.wait { impostor.events.last == "disconnected 🦊 Fox" })
        #expect(!impostor.events.contains { $0.hasPrefix("text") })
    }

    @Test func reconnectingToADeviceThatIsAsking_doesNotLetAnImpostorIn() async {
        let fox = Device("🦊 Fox"), impostor = Device("🦉 Owl")
        defer { fox.service.stop(); impostor.service.stop() }
        await impostor.finds(fox)
        impostor.service.connect(to: fox.peer, isReconnect: true)
        #expect(await Self.wait { fox.events.last == "reconnects 🦉 Owl" })
        // Auto-connect, while the user is still being asked.
        let expected = Peer(displayName: "🦉 Owl", deviceID: impostor.id, keyFingerprint: "the real owl's key")
        fox.service.connect(to: expected, isReconnect: true)
        #expect(await Self.wait { fox.events.last == "disconnected 🦉 Owl" })
        #expect(fox.events == ["reconnects 🦉 Owl", "wrong key 🦉 Owl", "disconnected 🦉 Owl"])
        #expect(!impostor.events.contains { $0.hasPrefix("connected") })
        // The request is still there for the user to answer.
        fox.service.acceptInvitation(from: impostor.peer)
        #expect(await Self.wait { impostor.events.last == "connected 🦊 Fox" })
    }

    @Test func reconnectingToADeviceThatIsAsking_withTheRightKey_connects() async {
        let fox = Device("🦊 Fox"), owl = Device("🦉 Owl")
        defer { fox.service.stop(); owl.service.stop() }
        await owl.finds(fox)
        owl.service.connect(to: fox.peer, isReconnect: true)
        #expect(await Self.wait { fox.events.last == "reconnects 🦉 Owl" })
        fox.service.connect(to: Peer(displayName: "🦉 Owl", deviceID: owl.id, keyFingerprint: owl.certificate.fingerprint), isReconnect: true)
        #expect(await Self.wait { fox.events.last == "connected 🦉 Owl" && owl.events.last == "connected 🦊 Fox" })
    }

    @Test func theRightKeyReconnects() async {
        let fox = Device("🦊 Fox"), owl = Device("🦉 Owl")
        defer { fox.service.stop(); owl.service.stop() }
        owl.acceptsAll = true
        await fox.finds(owl)
        fox.service.connect(to: Peer(displayName: "🦉 Owl", deviceID: owl.id, keyFingerprint: owl.certificate.fingerprint), isReconnect: true)
        #expect(await Self.wait { fox.events.last == "connected 🦉 Owl" })
        #expect(owl.events.first == "reconnects 🦊 Fox")
    }

    @Test func aStolenIDCannotTakeOverAConnection() async {
        let (fox, owl) = await connectedPair()
        let thief = Device("🦊 Fox", id: fox.id)
        defer { fox.service.stop(); owl.service.stop(); thief.service.stop() }
        await thief.finds(owl)
        thief.service.connect(to: owl.peer, isReconnect: true)
        #expect(await Self.wait { thief.events.last == "disconnected 🦉 Owl" })
        #expect(owl.events == ["asked 🦊 Fox", "connected 🦊 Fox"])
        fox.service.send(text: "still here", to: owl.peer)
        #expect(await Self.wait { owl.events.last == "text still here from 🦊 Fox" })
    }

    @Test func aDeviceThatRestartedReplacesItsOldConnection() async {
        let (fox, owl) = await connectedPair()
        let again = Device("🦊 Fox", id: fox.id, certificate: fox.certificate)
        defer { fox.service.stop(); owl.service.stop(); again.service.stop() }
        await again.finds(owl)
        again.service.connect(to: owl.peer, isReconnect: true)
        #expect(await Self.wait { again.events.last == "connected 🦉 Owl" })
        #expect(owl.events.suffix(3) == ["disconnected 🦊 Fox", "reconnects 🦊 Fox", "connected 🦊 Fox"])
    }

    // MARK: - Connected

    @Test func textsKeepTheirOrder_andPingsAreAnswered() async {
        let (fox, owl) = await connectedPair()
        defer { fox.service.stop(); owl.service.stop() }
        for number in 0..<50 { fox.service.send(text: "\(number)", to: owl.peer) }
        #expect(await Self.wait { owl.events.last == "text 49 from 🦊 Fox" })
        #expect(owl.events.filter { $0.hasPrefix("text") } == (0..<50).map { "text \($0) from 🦊 Fox" })
        owl.service.sendPing(to: fox.peer)
        #expect(await Self.wait { owl.events.last == "pong 🦊 Fox" })
    }

    @Test func bothDevicesGetTheSameCode_andTheAnswer() async {
        let (fox, owl) = await connectedPair()
        defer { fox.service.stop(); owl.service.stop() }
        owl.service.compareKeys(with: fox.peer)
        #expect(await Self.wait { fox.codes.count == 1 && owl.codes.count == 1 })
        #expect(fox.codes == owl.codes && fox.codes.first?.count == 6)
        // The code covers the key the device proved.
        #expect(fox.peers.last?.keyFingerprint == owl.certificate.fingerprint)
        fox.service.answerComparison(true, to: owl.peer)
        #expect(await Self.wait { owl.events.last == "same code 🦊 Fox" })
        // Another comparison has another code.
        fox.service.compareKeys(with: owl.peer)
        #expect(await Self.wait { fox.codes.count == 2 && owl.codes.count == 2 })
        #expect(fox.codes == owl.codes && Set(fox.codes).count == 2)
    }

    /// Someone in between could otherwise try until a code fits.
    @Test func startingOverAgainAndAgain_isRefused_alsoAfterConnectingAgain() async {
        let (fox, owl) = await connectedPair()
        defer { fox.service.stop(); owl.service.stop() }
        let limit = NetworkNearbyService.maxComparisonsAnswered
        for _ in 0..<limit { fox.service.compareKeys(with: owl.peer) }
        fox.service.sendPing(to: owl.peer)
        #expect(await Self.wait { fox.events.contains("pong 🦉 Owl") })
        #expect(!fox.events.contains("other code 🦉 Owl"))
        fox.service.disconnect(from: owl.peer)
        #expect(await Self.wait { owl.events.last == "disconnected 🦊 Fox" })
        fox.service.connect(to: owl.peer, isReconnect: true)
        #expect(await Self.wait { fox.events.last == "connected 🦉 Owl" })
        let shown = owl.codes.count
        fox.service.compareKeys(with: owl.peer)
        #expect(await Self.wait { fox.events.last == "other code 🦉 Owl" })
        #expect(owl.codes.count == shown)
    }

    @Test func bothAskingAtOnce_stillGetOneCode() async {
        let (fox, owl) = await connectedPair()
        defer { fox.service.stop(); owl.service.stop() }
        fox.service.compareKeys(with: owl.peer)
        owl.service.compareKeys(with: fox.peer)
        #expect(await Self.wait { !fox.codes.isEmpty && !owl.codes.isEmpty })
        fox.service.sendPing(to: owl.peer)
        #expect(await Self.wait { fox.events.last == "pong 🦉 Owl" })
        #expect(fox.codes == owl.codes && fox.codes.count == 1)
    }

    @Test func disconnectingTellsBoth_andTheyCanConnectAgain() async {
        let (fox, owl) = await connectedPair()
        defer { fox.service.stop(); owl.service.stop() }
        owl.service.disconnect(from: fox.peer)
        #expect(await Self.wait { fox.events.last == "disconnected 🦉 Owl" && owl.events.last == "disconnected 🦊 Fox" })
        #expect(fox.tokens.outboundPass(for: owl.id) == nil)
        fox.service.connect(to: owl.peer, isReconnect: true)
        #expect(await Self.wait { fox.events.last == "connected 🦉 Owl" })
    }

    @Test func leavingTheAppTellsEveryoneConnected() async {
        // From the side that asked, and from the side that was asked.
        for foxLeaves in [true, false] {
            let (fox, owl) = await connectedPair()
            (foxLeaves ? fox : owl).service.stop()
            let staying = foxLeaves ? owl : fox, name = foxLeaves ? "🦊 Fox" : "🦉 Owl"
            // Far sooner than the 60 s after which a silent connection ends.
            #expect(await Self.wait(polls: 300) { staying.events.last == "disconnected \(name)" })
            staying.service.stop()
        }
    }

    @Test func oneDeviceLeavingDoesNotTouchTheOthers() async {
        let (fox, owl) = await connectedPair()
        let bear = Device("🐻 Bear")
        defer { fox.service.stop(); owl.service.stop(); bear.service.stop() }
        await bear.finds(owl)
        bear.service.connect(to: owl.peer, isReconnect: false)
        #expect(await Self.wait { bear.events.last == "connected 🦉 Owl" })
        fox.service.stop()
        #expect(await Self.wait { owl.events.last == "disconnected 🦊 Fox" })
        bear.service.send(text: "hello", to: owl.peer)
        #expect(await Self.wait { owl.events.last == "text hello from 🐻 Bear" })
    }

    @Test func aNewNameReachesTheOtherDevice_overTheSameConnection() async {
        let (fox, owl) = await connectedPair()
        defer { fox.service.stop(); owl.service.stop() }
        fox.service.start(displayName: "🐺 Wolf", deviceID: fox.id)
        owl.service.start(displayName: "🦆 Duck", deviceID: owl.id)
        #expect(await Self.wait { owl.events.last == "found 🐺 Wolf" && fox.events.last == "found 🦆 Duck" })
        fox.service.send(text: "still here", to: owl.peer)
        #expect(await Self.wait { owl.events.last == "text still here from 🐺 Wolf" })
        #expect(!(fox.events + owl.events).contains { $0.hasPrefix("disconnected") })
    }

    // MARK: - Files

    @Test func filesArriveIntact_inBothDirections() async throws {
        let (fox, owl) = await connectedPair()
        defer { fox.service.stop(); owl.service.stop() }
        let big = Data((0..<5_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31) }), empty = Data()
        let urls = try [file(big), file(empty)]
        var outcomes = 0
        let progress = fox.service.sendFiles([
            FileToSend(url: urls[0], name: "big.bin", index: 0, total: 2),
            FileToSend(url: urls[1], name: "empty.bin", index: 1, total: 2),
        ], to: owl.peer) { result in if case .success = result { outcomes += 1 } }
        #expect(await Self.wait { outcomes == 2 && owl.received.count == 2 })
        #expect(owl.received.first { $0.name == "big.bin" }?.data == big)
        #expect(owl.received.first { $0.name == "empty.bin" }?.data == empty)
        #expect(owl.events.filter { $0 == "starting 2 🦊 Fox" }.count == 1)
        #expect(progress.allSatisfy { $0.fractionCompleted == 1 } && !owl.service.isReceiving)

        _ = owl.service.sendMedia([
            MediaFileToSend(url: urls[0], logicalIndex: 0, logicalTotal: 1, kind: .livePhotoStill, suggestedName: "IMG_1"),
            MediaFileToSend(url: urls[0], logicalIndex: 0, logicalTotal: 1, kind: .livePhotoVideo, suggestedName: "IMG_1"),
        ], to: fox.peer) { _ in }
        #expect(await Self.wait { fox.received.count == 2 })
        #expect(Set(fox.received.map(\.name)) == ["IMG_1 lp", "IMG_1 lpv"] && fox.received.allSatisfy { $0.data == big })
    }

    /// An upload's progress comes back over the connection.
    @Test func theReceiverReportsWhatHasArrived() async {
        let (fox, owl) = await connectedPair()
        defer { fox.service.stop(); owl.service.stop() }
        owl.service.reportReceived(5, ofItem: "t/0/r", to: fox.peer)
        owl.service.reportReceived(9, ofItem: "t/0/r", to: fox.peer)
        #expect(await Self.wait { fox.reports == [5, 9] })
    }

    @Test func cancellingAFileDropsTheBatch_andLeavesNothingBehind() async throws {
        let (fox, owl) = await connectedPair()
        defer { fox.service.stop(); owl.service.stop() }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).bin")
        // 4 GB that takes no space: far too much to finish before the cancel.
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: 4 << 30)
        try handle.close()
        defer { try? FileManager.default.removeItem(at: url) }

        var outcome: Result<Void, TransferSendError>?
        let progress = fox.service.sendFiles([FileToSend(url: url, name: "huge.bin", index: 0, total: 1)], to: owl.peer) { outcome = $0 }
        #expect(await Self.wait { owl.service.isReceiving && (progress.first?.completedUnitCount ?? 0) > 0 })
        #expect(fox.screenStaysOn && owl.screenStaysOn)
        progress.first?.cancel()
        #expect(await Self.wait { outcome != nil && owl.events.contains("abandoned 🦊 Fox") && !owl.service.isReceiving })
        #expect(await Self.wait { !fox.screenStaysOn && !owl.screenStaysOn })
        guard case .failure(.cancelled) = outcome else { Issue.record("expected a cancellation, got \(String(describing: outcome))"); return }
        #expect(owl.received.isEmpty)
        // The connection is still good.
        fox.service.send(text: "ok", to: owl.peer)
        #expect(await Self.wait { owl.events.last == "text ok from 🦊 Fox" }, "\(owl.events) \(fox.events)")
    }

    @Test func aMissingFileFails() async {
        let (fox, owl) = await connectedPair()
        defer { fox.service.stop(); owl.service.stop() }
        var outcome: Result<Void, TransferSendError>?
        _ = fox.service.sendFiles(
            [FileToSend(url: URL(fileURLWithPath: "/nope"), name: "nope", index: 0, total: 1)], to: owl.peer) { outcome = $0 }
        #expect(await Self.wait { outcome != nil })
        guard case .failure(.sourceFileMissing) = outcome else { Issue.record("got \(String(describing: outcome))"); return }
    }

    // MARK: - Found devices

    @Test func aDeviceListedTwiceIsLostOnlyWhenBothEntriesGo() {
        let fox = Device("🦊 Fox"), owl = UUID()
        defer { fox.service.stop() }
        func entry(_ instance: String, _ name: String = "🦉 Owl") -> NetworkNearbyService.Found {
            .init(deviceID: owl, name: name, instance: instance, endpoint: .hostPort(host: "127.0.0.1", port: 1))
        }
        fox.service.devicesFound([entry("old")])
        fox.service.devicesFound([entry("old"), entry("new", "🦉 New")])
        fox.service.devicesFound([entry("new", "🦉 New")])
        fox.service.devicesFound([])
        #expect(fox.events == ["found 🦉 Owl", "found 🦉 New", "lost 🦉 New"])
    }

    @Test func aDeviceDoesNotFindItself() {
        let fox = Device("🦊 Fox")
        defer { fox.service.stop() }
        fox.service.devicesFound([.init(deviceID: fox.id, name: "🦊 Fox", instance: "a", endpoint: .hostPort(host: "127.0.0.1", port: 1))])
        #expect(fox.events.isEmpty)
    }
}
