import Foundation
import Testing
@testable import FileTransfer

private final class MockAdRemovalGate: AdRemovalGate, @unchecked Sendable {
    var adFree = false
    var purchaseResult: Result<Bool, AdRemovalError> = .success(true)
    var restoreResult = false
    let stream: AsyncStream<Bool>
    let continuation: AsyncStream<Bool>.Continuation

    init() { (stream, continuation) = AsyncStream.makeStream(of: Bool.self) }

    func isAdFree() async -> Bool { adFree }
    func displayPrice() async -> String? { "$1.99" }
    func purchase() async throws(AdRemovalError) -> Bool { try purchaseResult.get() }
    func restore() async -> Bool { restoreResult }
    func entitlementUpdates() -> AsyncStream<Bool> { stream }
}

@MainActor
struct AdBannerViewModelTests {
    @Test func showsBannerWithPriceWhenNotPurchased() async {
        let vm = AdBannerViewModel(gate: MockAdRemovalGate())
        #expect(vm.showsBanner == false)   // hidden until checked: no flash for paying users
        await vm.start()
        #expect(vm.showsBanner)
        #expect(vm.price == "$1.99")
    }

    @Test func staysHiddenWhenAlreadyAdFree() async {
        let gate = MockAdRemovalGate(); gate.adFree = true
        let vm = AdBannerViewModel(gate: gate)
        await vm.start()
        #expect(vm.showsBanner == false)
    }

    @Test func successfulPurchaseHidesBanner() async {
        let vm = AdBannerViewModel(gate: MockAdRemovalGate())
        await vm.start()
        await vm.removeAds()
        #expect(vm.showsBanner == false)
        #expect(vm.isPurchasing == false)
    }

    @Test func cancelledPurchaseKeepsBannerWithoutError() async {
        let gate = MockAdRemovalGate(); gate.purchaseResult = .success(false)
        let vm = AdBannerViewModel(gate: gate)
        await vm.start()
        await vm.removeAds()
        #expect(vm.showsBanner)
        #expect(vm.errorMessage == nil)
    }

    @Test func failedPurchaseShowsError() async {
        let gate = MockAdRemovalGate(); gate.purchaseResult = .failure(.productUnavailable)
        let vm = AdBannerViewModel(gate: gate)
        await vm.start()
        await vm.removeAds()
        #expect(vm.showsBanner)
        #expect(vm.errorMessage == AdBannerViewModel.message(for: .productUnavailable))
    }

    @Test func restoreWithoutPurchaseExplains() async {
        let vm = AdBannerViewModel(gate: MockAdRemovalGate())
        await vm.start()
        await vm.restore()
        #expect(vm.showsBanner)
        #expect(vm.errorMessage != nil)
    }

    @Test func externalEntitlementChangeHidesBanner() async throws {
        let gate = MockAdRemovalGate()
        let vm = AdBannerViewModel(gate: gate)
        await vm.start()
        gate.continuation.yield(true)
        for _ in 0..<50 where vm.showsBanner { try await Task.sleep(for: .milliseconds(10)) }
        #expect(vm.showsBanner == false)
    }
}
