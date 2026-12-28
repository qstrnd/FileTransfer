@testable import Domain
@testable import FileTransfer
import Foundation
import os
import Testing

@MainActor
struct TelemetryDeckUsageServiceTests {
    private let defaults: UserDefaults
    private let requests = OSAllocatedUnfairLock<[URLRequest]>(initialState: [])
    /// What the service answers; nil is no connection.
    private let status = OSAllocatedUnfairLock<Int?>(initialState: 200)

    init() throws {
        defaults = try #require(UserDefaults(suiteName: "TelemetryDeckUsageServiceTests-\(UUID().uuidString)"))
    }

    private func service(startsOn: Bool = true) -> TelemetryDeckUsageService {
        TelemetryDeckUsageService(
            appID: "APP", namespace: "com.example", version: "1.0", device: "iPhone", isTest: true, startsOn: startsOn, defaults: defaults,
            // 14:35:12
            now: { Date(timeIntervalSince1970: 1_798_382_112) }
        ) { [requests, status] request in
            requests.withLock { $0.append(request) }
            guard let status = status.withLock({ $0 }) else { throw URLError(.notConnectedToInternet) }
            return (Data(), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
    }

    private var sent: [[[String: String]]] {
        get throws { try requests.withLock { $0 }.map { try JSONDecoder().decode([[String: String]].self, from: #require($0.httpBody)) } }
    }

    /// The whole of it, so that nothing else slips in unnoticed.
    @Test func sendsTheEventAndNothingAboutThePerson() async throws {
        let service = service()
        service.count(.browserJoined(system: "Windows"))
        await service.sending?.value
        #expect(requests.withLock { $0.first?.url?.absoluteString } == "https://nom.telemetrydeck.com/v3/com.example/")
        #expect(requests.withLock { $0.first?.httpMethod } == "POST")
        #expect(try sent == [[[
            "type": "Browser.joined", "Browser.system": "Windows", "appID": "APP", "clientUser": "everyone",
            "isTestMode": "true", "receivedAt": "2026-12-27T14:00:00Z",
            "App.version": "1.0", "App.device": "iPhone", "App.isFirstTime": "true",
        ]]])
    }

    @Test func tellsTheFirstTimeOnlyOnceAcrossLaunches() async throws {
        for _ in 0..<2 {
            let service = service()
            service.count(.sendStarted(.media, items: 3, to: .app, from: .app))
            await service.sending?.value
        }
        #expect(try sent.flatMap(\.self).map { $0["App.isFirstTime"] } == ["true", "false"])
    }

    @Test func eventsWaitForTheInternetAndTheNextLaunch() async throws {
        status.withLock { $0 = nil }
        let offline = service()
        offline.count(.profileCreated)
        await offline.sending?.value
        status.withLock { $0 = 200 }
        let next = service()
        next.count(.browserPageOpened)
        await next.sending?.value
        #expect(try sent.last?.map { $0["type"] } == ["Setup.profileCreated", "Browser.pageOpened"])
        next.count(.removeAdsOpened)
        await next.sending?.value
        #expect(try sent.last?.map { $0["type"] } == ["RemoveAds.opened"], "nothing goes twice")
    }

    @Test func aRefusedEventDoesNotHoldUpTheRest() async throws {
        status.withLock { $0 = 422 }
        let service = service()
        service.count(.profileCreated)
        await service.sending?.value
        status.withLock { $0 = 200 }
        service.count(.browserPageOpened)
        await service.sending?.value
        #expect(try sent.last?.map { $0["type"] } == ["Browser.pageOpened"])
    }

    @Test func whereItStartsOffNothingIsCountedUntilTurnedOn() async throws {
        service(startsOn: false).count(.profileCreated)
        #expect(requests.withLock { $0.isEmpty })
        let abroad = service(startsOn: true)
        #expect(!abroad.isOn, "another region doesn't turn it on")
        abroad.isOn = true
        abroad.count(.browserPageOpened)
        await abroad.sending?.value
        #expect(try sent.last?.map { $0["type"] } == ["Browser.pageOpened"])
    }

    @Test func startsOffWhereAYesIsNeeded() {
        for region in ["DE", "AT", "BE", "NL", "PL", nil] { #expect(!UsageConsentPolicy.startsOn(region: region)) }
        for region in ["FR", "ES", "IT", "GB", "CH", "US", "JP", "BR"] { #expect(UsageConsentPolicy.startsOn(region: region)) }
    }

    @Test func offCountsNothingAndKeepsNothing() async throws {
        status.withLock { $0 = nil }
        let service = service()
        service.count(.profileCreated)
        await service.sending?.value
        service.isOn = false
        status.withLock { $0 = 200 }
        service.count(.browserPageOpened)
        #expect(requests.withLock { $0.count } == 1)
        #expect(!self.service().isOn, "the choice is kept")
        #expect(defaults.stringArray(forKey: "ft.usageMilestones") == nil)
        service.isOn = true
        service.count(.removeAdsOpened)
        await service.sending?.value
        #expect(try sent.last?.map { $0["type"] } == ["RemoveAds.opened"])
    }

    @Test func keepsOnlySoManyWithoutInternet() async throws {
        status.withLock { $0 = nil }
        let service = service()
        for _ in 0..<(TelemetryDeckUsageService.mostWaiting + 5) { service.count(.browserPageOpened) }
        await service.sending?.value
        service.count(.profileCreated)
        await service.sending?.value
        #expect(try sent.last?.count == TelemetryDeckUsageService.mostWaiting)
        #expect(try sent.last?.last?["type"] == "Setup.profileCreated")
    }
}
