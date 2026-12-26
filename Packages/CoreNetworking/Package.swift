// swift-tools-version: 6.2
import PackageDescription

// A small HTTP server, device certificates and address lookups on the Network framework.
let plainSettings: [SwiftSetting] = [
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .enableUpcomingFeature("InferIsolatedConformances"),
    .enableUpcomingFeature("MemberImportVisibility"),
]

let package = Package(
    name: "CoreNetworking",
    platforms: [.iOS(.v26), .macCatalyst(.v26), .macOS(.v26)],
    products: [
        .library(name: "CoreNetworking", targets: ["CoreNetworking"]),
    ],
    dependencies: [
        .package(path: "../CoreUtilities"),
    ],
    targets: [
        .target(name: "CoreNetworking", dependencies: [.product(name: "CoreUtilities", package: "CoreUtilities")], swiftSettings: plainSettings),
        .testTarget(name: "CoreNetworkingTests", dependencies: ["CoreNetworking"]),
    ],
    swiftLanguageModes: [.v6]
)
