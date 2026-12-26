// swift-tools-version: 6.2
import PackageDescription

// Views and view helpers that know nothing about any app.
let settings: [SwiftSetting] = [
    .defaultIsolation(MainActor.self),
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .enableUpcomingFeature("InferIsolatedConformances"),
    .enableUpcomingFeature("MemberImportVisibility"),
]

let package = Package(
    name: "CoreUI",
    platforms: [.iOS(.v26), .macCatalyst(.v26)],
    products: [
        .library(name: "CoreUI", targets: ["CoreUI"]),
    ],
    targets: [
        .target(name: "CoreUI", swiftSettings: settings),
    ],
    swiftLanguageModes: [.v6]
)
