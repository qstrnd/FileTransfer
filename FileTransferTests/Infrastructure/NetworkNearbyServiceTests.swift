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
    final class Device: NearbySessionServiceDelegate {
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

        @MainActor private final class Known { weak var device: Device? }
        @MainActor private final class Screen { var onChange: (Bool) -> Void = { _ in } }

        var known: [UUID] = []
        let announcement: DeviceAnnouncement

        init(_ name: String, certificate: DeviceCertificate? = nil, timeout: Duration = .seconds(30), introductionTime: Duration = .seconds(5),
             questionTime: Duration = .seconds(10), introduce: @escaping (String) -> PeerIntroduction = { PeerIntroduction(name: $0) }) {
            self.name = name
            let own = certificate ?? DeviceCertificate(key: P256.Signing.PrivateKey(), name: "Test")!
            self.certificate = own
            id = own.deviceID
            announcement = DeviceAnnouncement(of: own.deviceID)
            let knows = Known()
            let screen = Screen()
            service = NetworkNearbyService(
                certificate: own, knownDevices: { knows.device?.known ?? [] }, uploadAuthorizer: tokens, usesBonjour: false, requestTimeout: timeout, introductionTime: introductionTime,
                questionTime: questionTime, introduce: introduce,
                keepScreenOn: { screen.onChange($0) })
            screen.onChange = { [weak self] in self?.screenStaysOn = $0 }
            knows.device = self
            service.delegate = self
            service.start(displayName: name)
        }

        var peer: Peer { Peer(displayName: name, deviceID: id) }

        /// - Parameter pretending: announces itself as this device.
        func entry(pretending: Device? = nil) -> NetworkNearbyService.Found {
            .init(
                announcement: (pretending ?? self).announcement, name: (pretending ?? self).name,
                endpoint: .hostPort(host: "127.0.0.1", port: service.port ?? 1))
        }

        /// Finds devices this one has met before. The peer is known by its ID.
        func finds(_ others: Device...) async {
            #expect(await NetworkNearbyServiceTests.wait { others.allSatisfy { $0.service.port != nil } })
            known += others.map(\.id)
            service.devicesFound(others.map { $0.entry() })
        }

        private func log(_ event: String, _ peer: Peer) { events.append("\(event) \(peer.displayName)"); peers.append(peer) }
        func didDiscover(peer: Peer) { log("found", peer) }
        func didLose(peer: Peer) { log("lost", peer) }
        func didConnect(peer: Peer) { log("connected", peer) }
        func didDisconnect(peer: Peer) { log("disconnected", peer) }
        var goodbyes: [Peer] = []
        func didSayGoodbye(peer: Peer) { goodbyes.append(peer) }
        func didFindIncompatible(peer: Peer, _ compatibility: PeerCompatibility) { log("\(compatibility)", peer) }
        func didReceiveInvitation(from peer: Peer) { log("asked", peer); if acceptsAll { service.acceptInvitation(from: peer) } }
        func didReceiveReconnectInvitation(from peer: Peer) { log("reconnects", peer); if acceptsAll { service.acceptInvitation(from: peer) } }
        func didCancelInvitation(from peer: Peer) { log("cancelled", peer) }
        var identified: [(Peer, Peer)] = []
        func didIdentify(_ peer: Peer, as known: Peer) { identified.append((peer, known)) }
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
    static func wait(polls: Int = 1500, _ condition: () -> Bool) async -> Bool {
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
        fox.service.start(displayName: fox.name)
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

    /// Before iOS 26.4 the system stops the app when it cancels something on a
    /// connection that has just ended.
    @Test(arguments: 0..<12) func hangingUpRightAfterTheOtherDevice(step: Int) async {
        let fox = Device("🦊 Fox", timeout: .milliseconds(120)), owl = Device("🦉 Owl")
        await fox.finds(owl)
        fox.service.connect(to: owl.peer, isReconnect: false)
        #expect(await Self.wait { fox.events.contains("disconnected 🦉 Owl") })
        Self.holdUp(microseconds: UInt32(step) * 200)
        fox.service.stop()
        owl.service.stop()
        for _ in 0..<5 { try? await Task.sleep(for: .milliseconds(10)) }
    }

    /// What someone said before a busy moment is read after it.
    @Test(arguments: [2, 5]) func aRequestSurvivesAppsBeingHeldUp(after milliseconds: Int) async {
        let fox = Device("🦊 Fox"), owl = Device("🦉 Owl", introductionTime: .milliseconds(500))
        defer { fox.service.stop(); owl.service.stop() }
        owl.acceptsAll = true
        await fox.finds(owl)
        fox.service.connect(to: owl.peer, isReconnect: false)
        try? await Task.sleep(for: .milliseconds(milliseconds))
        Self.holdUp(microseconds: 600_000)
        #expect(await Self.wait { fox.events.last == "connected 🦉 Owl" }, "\(fox.events) \(owl.events)")
    }

    private static func holdUp(microseconds: UInt32) { usleep(microseconds) }

    /// Those over the limit are turned away, and the device goes on. Before
    /// iOS 26.4 the system stops the app when it's the last to hold one.
    @Test func tooManyStrangers_areTurnedAway() async throws {
        let owl = Device("🦉 Owl")
        defer { owl.service.stop() }
        let crowd = (0..<(NetworkNearbyService.maxStrangersPerHost + 4)).map { Device("\($0)") }
        defer { crowd.forEach { $0.service.stop() } }
        for one in crowd { await one.finds(owl) }
        for one in crowd { one.service.connect(to: owl.peer, isReconnect: false) }
        let limit = NetworkNearbyService.maxStrangersPerHost
        func asked() -> Int { owl.events.filter { $0.hasPrefix("asked") }.count }
        #expect(await Self.wait { asked() == limit })
        // The others hear nothing. As long as the system may take to clean up.
        for _ in 0..<150 { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(asked() == limit)

        // There's room again once the others are gone.
        crowd.forEach { $0.service.stop() }
        #expect(await Self.wait { owl.events.filter { $0.hasPrefix("cancelled") }.count >= limit })
        let fox = Device("🦊 Fox")
        defer { fox.service.stop() }
        owl.acceptsAll = true
        await fox.finds(owl)
        fox.service.connect(to: owl.peer, isReconnect: false)
        #expect(await Self.wait { fox.events.last == "connected 🦉 Owl" })
    }

    // MARK: - Versions

    private static func version(_ version: Int, talksTo minimum: Int?) -> (String) -> PeerIntroduction {
        { PeerIntroduction(name: $0, version: version, minimumVersion: minimum) }
    }

    @Test(arguments: [true, false]) func versionsThatDontFit_areSaidOnBoth_beforeAnyoneIsAsked(newerOneAsks: Bool) async {
        let old = Device("🦊 Fox", introduce: Self.version(2, talksTo: 2)), new = Device("🦉 Owl", introduce: Self.version(3, talksTo: 3))
        defer { old.service.stop(); new.service.stop() }
        let (asking, asked) = newerOneAsks ? (new, old) : (old, new)
        asked.acceptsAll = true
        await asking.finds(asked)
        asking.service.connect(to: asked.peer, isReconnect: false)
        #expect(await Self.wait { asking.events.last == "disconnected \(asked.name)" && !asked.events.isEmpty })
        #expect(old.events.contains("needsUpdateHere 🦉 Owl") && new.events.contains("needsUpdateThere 🦊 Fox"))
        #expect(asked.events.count == 1, "no request, and no end of one")
        #expect(asking.events.count == 3, "found, incompatible, disconnected")
        #expect(asking.tokens.outboundPass(for: asked.id) == nil && asked.tokens.outboundPass(for: asking.id) == nil)
    }

    @Test func aNewerVersionThatStillTalksToThisOne_connects() async {
        let old = Device("🦊 Fox", introduce: Self.version(2, talksTo: nil)), new = Device("🦉 Owl", introduce: Self.version(3, talksTo: 2))
        defer { old.service.stop(); new.service.stop() }
        new.acceptsAll = true
        await old.finds(new)
        old.service.connect(to: new.peer, isReconnect: false)
        #expect(await Self.wait { old.events.last == "connected 🦉 Owl" && new.events.last == "connected 🦊 Fox" })
    }

    /// Apps from before the check accept anyone.
    @Test func anOldAppThatAcceptsWithoutComparing_isLeftAgain() async {
        var isAccepting = false
        let old = Device("🦊 Fox", introduce: { name in
            // It looks at its own introduction once before it answers. Let that pass.
            defer { isAccepting = true }
            return PeerIntroduction(name: name, version: isAccepting ? 2 : 3, minimumVersion: nil)
        })
        let new = Device("🦉 Owl", introduce: Self.version(3, talksTo: 3))
        defer { old.service.stop(); new.service.stop() }
        old.acceptsAll = true
        await new.finds(old)
        new.service.connect(to: old.peer, isReconnect: false)
        #expect(await Self.wait { new.events.last == "disconnected 🦊 Fox" && old.events.last == "disconnected 🦉 Owl" })
        #expect(new.events == ["found 🦊 Fox", "needsUpdateThere 🦊 Fox", "disconnected 🦊 Fox"])
        #expect(old.goodbyes == [new.peer], "so it doesn't try again by itself")
    }

    // MARK: - Identity

    /// Anybody can repeat what a device announces, but not prove its key.
    @Test func someoneElseAnsweringForAKnownDevice_isRefused() async {
        let fox = Device("🦊 Fox"), owl = Device("🦉 Owl"), impostor = Device("👻 Ghost")
        defer { for device in [fox, owl, impostor] { device.service.stop() } }
        impostor.acceptsAll = true
        fox.known = [owl.id]
        #expect(await Self.wait { impostor.service.port != nil })
        fox.service.devicesFound([impostor.entry(pretending: owl)])
        fox.service.connect(to: owl.peer, isReconnect: true)
        #expect(await Self.wait { fox.events.last == "disconnected 🦉 Owl" })
        #expect(fox.events == ["found 🦉 Owl", "lost 🦉 Owl", "disconnected 🦉 Owl"], "not offered again")
        fox.service.send(text: "secret", to: owl.peer)
        #expect(await Self.wait { impostor.events.last == "disconnected 🦊 Fox" })
        #expect(!impostor.events.contains { $0.hasPrefix("text") })
    }

    /// Nor keep the real one from being reached.
    @Test func theRealDeviceIsFoundBehindAnImpostor() async {
        let fox = Device("🦊 Fox"), owl = Device("🦉 Owl"), impostor = Device("👻 Ghost")
        defer { for device in [fox, owl, impostor] { device.service.stop() } }
        owl.acceptsAll = true
        impostor.acceptsAll = true
        fox.known = [owl.id]
        #expect(await Self.wait { impostor.service.port != nil && owl.service.port != nil })
        // Announced by the owl's launch before, which someone recorded.
        let recorded = NetworkNearbyService.Found(
            announcement: DeviceAnnouncement(of: owl.id), name: owl.name, endpoint: impostor.entry().endpoint)
        fox.service.devicesFound([owl.entry(), recorded])
        fox.service.connect(to: owl.peer, isReconnect: true)
        #expect(await Self.wait { fox.events.last == "connected 🦉 Owl" })
        #expect(fox.peers.last?.keyFingerprint == owl.certificate.fingerprint)
        #expect(!fox.events.contains { $0.hasPrefix("disconnected") })
    }

    @Test func aStrangerIsListedUnderATemporaryID_untilItAnswers() async throws {
        let fox = Device("🦊 Fox"), owl = Device("🦉 Owl")
        defer { fox.service.stop(); owl.service.stop() }
        owl.acceptsAll = true
        #expect(await Self.wait { owl.service.port != nil })
        fox.service.devicesFound([owl.entry()])
        let stranger = try #require(fox.peers.last)
        #expect(stranger.deviceID != owl.id)
        fox.service.connect(to: stranger, isReconnect: false)
        #expect(await Self.wait { fox.events.last == "connected 🦉 Owl" })
        #expect(fox.identified.map(\.0) == [stranger] && fox.identified.map(\.1) == [owl.peer])
        #expect(fox.peers.last == owl.peer)
        // Recognised from now on.
        fox.service.refreshDiscovery()
        #expect(fox.peers.last == owl.peer)
    }

    @Test func aStrangerThatAsks_isTheOneInTheList() async throws {
        let fox = Device("🦊 Fox"), owl = Device("🦉 Owl")
        defer { fox.service.stop(); owl.service.stop() }
        await fox.finds(owl)
        #expect(await Self.wait { fox.service.port != nil })
        owl.service.devicesFound([fox.entry()])
        let stranger = try #require(owl.peers.last)
        fox.service.connect(to: owl.peer, isReconnect: false)
        #expect(await Self.wait { owl.events.last == "asked 🦊 Fox" })
        #expect(owl.identified.map(\.0) == [stranger] && owl.peers.last == fox.peer)
    }

    @Test func aReconnectSaysSo() async {
        let fox = Device("🦊 Fox"), owl = Device("🦉 Owl")
        defer { fox.service.stop(); owl.service.stop() }
        owl.acceptsAll = true
        await fox.finds(owl)
        fox.service.connect(to: owl.peer, isReconnect: true)
        #expect(await Self.wait { fox.events.last == "connected 🦉 Owl" })
        #expect(owl.events.first == "reconnects 🦊 Fox")
    }

    @Test func connectingToADeviceThatIsAsking_accepts() async {
        let fox = Device("🦊 Fox"), owl = Device("🦉 Owl")
        defer { fox.service.stop(); owl.service.stop() }
        await owl.finds(fox)
        owl.service.connect(to: fox.peer, isReconnect: true)
        #expect(await Self.wait { fox.events.last == "reconnects 🦉 Owl" })
        fox.service.connect(to: owl.peer, isReconnect: true)
        #expect(await Self.wait { fox.events.last == "connected 🦉 Owl" && owl.events.last == "connected 🦊 Fox" })
    }

    @Test func aDeviceThatRestartedReplacesItsOldConnection() async {
        let (fox, owl) = await connectedPair()
        let again = Device("🦊 Fox", certificate: fox.certificate)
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
        fox.service.start(displayName: "🐺 Wolf")
        owl.service.start(displayName: "🦆 Duck")
        #expect(await Self.wait { owl.events.last == "found 🐺 Wolf" && fox.events.last == "found 🦆 Duck" })
        fox.service.send(text: "still here", to: owl.peer)
        #expect(await Self.wait { owl.events.last == "text still here from 🐺 Wolf" })
        #expect(!(fox.events + owl.events).contains { $0.hasPrefix("disconnected") })
    }

    /// An upload's progress comes back over the connection.
    @Test func theReceiverReportsWhatHasArrived() async {
        let (fox, owl) = await connectedPair()
        defer { fox.service.stop(); owl.service.stop() }
        owl.service.reportReceived(5, ofItem: "t/0/r", to: fox.peer)
        owl.service.reportReceived(9, ofItem: "t/0/r", to: fox.peer)
        #expect(await Self.wait { fox.reports == [5, 9] })
    }

    /// A lost question would hold the transfer up for as long as the connection.
    @Test func aQuestionNobodyAnswers_givesUp() async throws {
        let fox = Device("🦊 Fox", questionTime: .milliseconds(500)), owl = Device("🦉 Owl")
        defer { fox.service.stop(); owl.service.stop() }
        owl.acceptsAll = true
        await fox.finds(owl)
        fox.service.connect(to: owl.peer, isReconnect: false)
        #expect(await Self.wait { fox.tokens.outboundPass(for: owl.id) != nil })
        var unanswered: [any UploadConnection] = []
        owl.service.onUpload = { unanswered.append($0) }
        let request = FileUploadRequest(
            endpoint: nil, serverKey: try #require(fox.tokens.outboundPass(for: owl.id)).serverKey, fileURL: try file(Data([1])),
            headers: [:], itemKey: "t/0/r", expectedBytes: 1)
        #expect(await fox.service.uploads.missingBytes(of: request) == .failed(.transport("no answer")))
        #expect(unanswered.count == 1)
        #expect(fox.events.last == "connected 🦉 Owl", "the connection stays")
    }

    // MARK: - Found devices

    @Test func aDeviceListedTwiceIsLostOnlyWhenBothEntriesGo() {
        let fox = Device("🦊 Fox"), owl = UUID()
        defer { fox.service.stop() }
        fox.known = [owl]
        func entry(_ name: String) -> NetworkNearbyService.Found {
            .init(announcement: DeviceAnnouncement(of: owl), name: name, endpoint: .hostPort(host: "127.0.0.1", port: 1))
        }
        let old = entry("🦉 Owl"), new = entry("🦉 New")
        fox.service.devicesFound([old])
        fox.service.devicesFound([old, new])
        fox.service.devicesFound([new])
        fox.service.devicesFound([])
        #expect(fox.events == ["found 🦉 Owl", "found 🦉 New", "lost 🦉 New"])
    }

    @Test func aDeviceDoesNotFindItself() {
        let fox = Device("🦊 Fox")
        defer { fox.service.stop() }
        fox.service.devicesFound([fox.entry()])
        #expect(fox.events.isEmpty)
    }
}
