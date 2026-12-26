// swift-tools-version: 6.2
import PackageDescription

// When to ask for a rating, and asking. The rules are pure and tested.
let settings: [SwiftSetting] = [
    .defaultIsolation(MainActor.self),
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .enableUpcomingFeature("InferIsolatedConformances"),
    .enableUpcomingFeature("MemberImportVisibility"),
]

let package = Package(
    name: "CoreRating",
    platforms: [.iOS(.v26), .macCatalyst(.v26)],
    products: [
        .library(name: "CoreRating", targets: ["CoreRating"]),
    ],
    targets: [
        .target(name: "CoreRating", swiftSettings: settings),
    ],
    swiftLanguageModes: [.v6]
)
