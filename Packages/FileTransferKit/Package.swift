// swift-tools-version: 6.2
import PackageDescription

// The app's own modules. What a target may import is exactly its dependency list,
// so an outward dependency does not compile. See docs/modules.md.
let settings: [SwiftSetting] = [
    .defaultIsolation(MainActor.self),
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .enableUpcomingFeature("InferIsolatedConformances"),
    .enableUpcomingFeature("MemberImportVisibility"),
]

let package = Package(
    name: "FileTransferKit",
    platforms: [.iOS(.v26), .macCatalyst(.v26)],
    products: [
        .library(name: "Domain", targets: ["Domain"]),
        .library(name: "ShareHandoff", targets: ["ShareHandoff"]),
        .library(name: "LiveActivity", targets: ["LiveActivity"]),
        .library(name: "Storage", targets: ["Storage"]),
        .library(name: "DataExchange", targets: ["DataExchange"]),
        .library(name: "AdsFeature", targets: ["AdsFeature"]),
        .library(name: "FeedbackFeature", targets: ["FeedbackFeature"]),
        .library(name: "HowItWorksFeature", targets: ["HowItWorksFeature"]),
        .library(name: "OnboardingFeature", targets: ["OnboardingFeature"]),
        .library(name: "TransferFeature", targets: ["TransferFeature"]),
    ],
    dependencies: [
        .package(path: "../CoreUtilities"),
        .package(path: "../CoreNetworking"),
        .package(path: "../CoreSystem"),
        .package(path: "../CoreUI"),
        .package(path: "../CoreRating"),
    ],
    targets: [
        .target(name: "Domain", dependencies: [.product(name: "CoreUtilities", package: "CoreUtilities"), .product(name: "CoreSystemInterfaces", package: "CoreSystem")], swiftSettings: settings),
        .target(name: "ShareHandoff", swiftSettings: settings),
        .target(name: "LiveActivity", swiftSettings: settings),
        .target(name: "Storage", dependencies: ["Domain", .product(name: "CoreUtilities", package: "CoreUtilities")], swiftSettings: settings),
        .target(name: "DataExchange", dependencies: ["Domain", "LiveActivity", .product(name: "CoreUtilities", package: "CoreUtilities"), .product(name: "CoreNetworking", package: "CoreNetworking"), .product(name: "CoreSystemInterfaces", package: "CoreSystem"), .product(name: "CoreSystem", package: "CoreSystem")], swiftSettings: settings),
        .target(name: "AdsFeature", dependencies: ["Domain", .product(name: "CoreUI", package: "CoreUI")], swiftSettings: settings),
        .target(name: "FeedbackFeature", dependencies: [.product(name: "CoreUI", package: "CoreUI")], swiftSettings: settings),
        .target(name: "HowItWorksFeature", dependencies: ["Domain", .product(name: "CoreSystemInterfaces", package: "CoreSystem"), .product(name: "CoreUI", package: "CoreUI")], swiftSettings: settings),
        .target(name: "OnboardingFeature", dependencies: ["Domain", .product(name: "CoreUtilities", package: "CoreUtilities"), .product(name: "CoreSystem", package: "CoreSystem"), .product(name: "CoreUI", package: "CoreUI")], swiftSettings: settings),
        .target(name: "TransferFeature", dependencies: ["Domain", "ShareHandoff", "AdsFeature", .product(name: "CoreUtilities", package: "CoreUtilities"), .product(name: "CoreSystemInterfaces", package: "CoreSystem"), .product(name: "CoreUI", package: "CoreUI"), .product(name: "CoreRating", package: "CoreRating")], swiftSettings: settings),
    ],
    swiftLanguageModes: [.v6]
)
