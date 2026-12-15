import Foundation
import Observation

/// State for the banner slot above the transfer curtain and its one-time
/// "Remove Ads" purchase. Hidden until the entitlement has been checked so
/// paying users never see it flash in.
@Observable
final class AdBannerViewModel {
    private(set) var showsBanner = false
    private(set) var price: String?
    private(set) var isPurchasing = false
    var errorMessage: String?

    private let gate: any AdRemovalGate
    private var updatesTask: Task<Void, Never>?

    init(gate: any AdRemovalGate) {
        self.gate = gate
    }

    func start() async {
        guard updatesTask == nil else { return }
        let updates = gate.entitlementUpdates()
        updatesTask = Task { [weak self] in
            for await adFree in updates { self?.showsBanner = !adFree }
        }
        showsBanner = !(await gate.isAdFree())
        if showsBanner { price = await gate.displayPrice() }
    }

    func removeAds() async {
        guard !isPurchasing else { return }
        isPurchasing = true
        defer { isPurchasing = false }
        do {
            if try await gate.purchase() { showsBanner = false }
        } catch {
            errorMessage = Self.message(for: error)
        }
    }

    func restore() async {
        if await gate.restore() {
            showsBanner = false
        } else {
            errorMessage = String(localized: "No previous purchase was found for this Apple Account.")
        }
    }

    nonisolated static func message(for error: AdRemovalError) -> String {
        switch error {
        case .productUnavailable: String(localized: "The App Store isn't reachable right now. Try again later.")
        case .purchaseFailed:     String(localized: "The purchase didn't go through. You haven't been charged.")
        case .verificationFailed: String(localized: "The App Store couldn't verify the purchase.")
        }
    }
}
