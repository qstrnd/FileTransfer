// swift-tools-version: 6.2
import PackageDescription

// Small, pure helpers. Imports nothing but the system: no UI, no other package.
let plainSettings: [SwiftSetting] = [
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .enableUpcomingFeature("InferIsolatedConformances"),
    .enableUpcomingFeature("MemberImportVisibility"),
]

let package = Package(
    name: "CoreUtilities",
    platforms: [.iOS(.v26), .macCatalyst(.v26), .macOS(.v26)],
    products: [
        .library(name: "CoreUtilities", targets: ["CoreUtilities"]),
    ],
    targets: [
        .target(name: "CoreUtilities", swiftSettings: plainSettings),
        .testTarget(name: "CoreUtilitiesTests", dependencies: ["CoreUtilities"]),
    ],
    swiftLanguageModes: [.v6]
)
