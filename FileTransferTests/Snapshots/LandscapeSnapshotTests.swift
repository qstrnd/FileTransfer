@testable import AdsFeature
@testable import CoreUI
@testable import DataExchange
@testable import Domain
@testable import FileTransfer
import SnapshotTesting
import SwiftUI
import Testing
@testable import TransferFeature
import UIKit

/// The device screen in landscape at the size, safe area and size classes of
/// the smallest, a regular and the largest iPhone, and a closed iPhone Duo. One
/// pinned simulator covers them all: the screen is laid out at that size and
/// scaled down to fit clear of the simulator's own safe area. The size classes matter because only the
/// largest iPhones are regular width.
@MainActor
@Suite(
    .serialized,
    .exclusiveScreen,
    .enabled(if: SnapshotDevice.isPinned, "Snapshots run only on the \(SnapshotDevice.name) simulator"),
    .snapshots(record: SnapshotDevice.recordMode)
)
struct LandscapeSnapshotTests {
    enum Phone: String, CaseIterable, Sendable {
        case se, pro, proMax
        /// iPhone Duo's outer screen turned sideways.
        case duoClosed

        var size: CGSize {
            switch self {
            case .se:     CGSize(width: 667, height: 375)
            case .pro:    CGSize(width: 874, height: 402)
            case .proMax: CGSize(width: 956, height: 440)
            case .duoClosed: CGSize(width: 678, height: 466)
            }
        }

        var safeArea: UIEdgeInsets {
            switch self {
            case .se:           .zero
            case .pro, .proMax: UIEdgeInsets(top: 0, left: 62, bottom: 21, right: 62)
            case .duoClosed:    UIEdgeInsets(top: 0, left: 84, bottom: 34, right: 0)
            }
        }

        var widthClass: UIUserInterfaceSizeClass { self == .proMax ? .regular : .compact }
    }

    @Test(arguments: Phone.allCases)
    func connected(_ phone: Phone) async throws {
        try await assertScreen(phone, peerCount: 4, showsAd: false, named: phone.rawValue)
    }

    /// Few and many peers, above the ad: as many as possible show at once,
    /// centred in the space that is left.
    @Test(arguments: Phone.allCases, [1, 2, 3, 5, 6, 7, 8, 10])
    func peers(_ phone: Phone, count: Int) async throws {
        try await assertScreen(phone, peerCount: count, showsAd: true, named: "\(phone.rawValue)-\(count)-ad")
    }

    /// Items shared from another app: devices stay in reach above the card,
    /// with the ad below it.
    @Test(arguments: Phone.allCases)
    func sharedItems(_ phone: Phone) async throws {
        try await assertScreen(phone, scenario: .sharedItems, peerCount: 4, showsAd: true, named: "\(phone.rawValue)-shared-ad")
    }

    /// The list of sends opens over the peers and leaves the curtain free.
    @Test(arguments: Phone.allCases)
    func sends(_ phone: Phone) async throws {
        try await assertScreen(phone, scenario: .sending, peerCount: 4, showsAd: true, named: "\(phone.rawValue)-sending-ad")
        try await assertScreen(phone, scenario: .sendingSeveral, peerCount: 4, showsAd: true, named: "\(phone.rawValue)-sending-several-ad")
    }

    private func assertScreen(
        _ phone: Phone, scenario: AppScenario.ID = .connected, peerCount: Int, showsAd: Bool, named name: String
    ) async throws {
        let scene = try #require(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first,
            "The test host has no window scene"
        )
        UIView.setAnimationsEnabled(false)
        // The Pasteboard button is dimmed when there's nothing to paste, and
        // a restarted simulator has nothing.
        UIPasteboard.general.string = "FileTransfer"
        defer { UIView.setAnimationsEnabled(true) }
        let coordinator = AppCoordinator(scenario: AppScenario(id: scenario, language: "en"))
        let viewModel = try #require(coordinator.searchViewModel)
        let adBanner = AdBannerViewModel(gate: ScenarioAdRemovalGate(adFree: !showsAd), ads: ScenarioAdGate())
        let screen = UIHostingController(rootView: Screen(viewModel: viewModel, adBanner: adBanner))
        screen.additionalSafeAreaInsets = phone.safeArea
        screen.traitOverrides.horizontalSizeClass = phone.widthClass
        screen.traitOverrides.verticalSizeClass = .compact
        let window = UIWindow(windowScene: scene)
        window.overrideUserInterfaceStyle = .light
        let container = UIViewController()
        window.rootViewController = container
        container.addChild(screen)
        container.view.addSubview(screen.view)
        screen.view.bounds = CGRect(origin: .zero, size: phone.size)
        screen.view.center = CGPoint(x: window.bounds.midX, y: window.bounds.midY)
        let scale = window.bounds.width / phone.size.width
        screen.view.transform = CGAffineTransform(scaleX: scale, y: scale)
        screen.didMove(toParent: container)
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        // Counted polls, not a clock (see ScreenSnapshotTests).
        for _ in 0..<300 where !(coordinator.scenarioWorld?.isSettled ?? true) {
            try? await Task.sleep(for: .milliseconds(20))
        }
        let service = try #require(coordinator.scenarioWorld?.service)
        for peer in viewModel.discoveredPeers.dropFirst(peerCount) {
            viewModel.disconnect(from: peer)
            service.delegate?.didLose(peer: peer)
        }
        let known = viewModel.discoveredPeers.count
        let extra = (known..<max(peerCount, known)).map { Peer(displayName: "🐢 Extra Turtle \($0)") }
        extra.forEach { service.delegate?.didDiscover(peer: $0) }
        // Or a rescan would bring back the lost ones and drop the extra ones.
        service.nearby = viewModel.discoveredPeers
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        format.opaque = true
        func picture() -> UIImage {
            UIGraphicsImageRenderer(size: phone.size, format: format).image { _ in
                screen.view.drawHierarchy(in: CGRect(origin: .zero, size: phone.size), afterScreenUpdates: true)
            }
        }
        // Done once it looks the same for a while. Counted, not a clock.
        var image = picture(), same = 0
        for _ in 0..<100 where same < 5 {
            try? await Task.sleep(for: .milliseconds(100))
            let next = picture()
            same = next.pngData() == image.pngData() ? same + 1 : 0
            image = next
        }
        assertSnapshot(
            of: image,
            as: .image(precision: 0.995, perceptualPrecision: 0.98),
            named: name,
            testName: "landscape"
        )
    }
}

private struct Screen: View {
    let viewModel: SearchViewModel
    let adBanner: AdBannerViewModel
    @Namespace private var hero

    var body: some View {
        SearchView(viewModel: viewModel, namespace: hero, adBanner: adBanner)
            .environment(\.freezesMotion, true)
    }
}
