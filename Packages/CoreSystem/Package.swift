// swift-tools-version: 6.2
import PackageDescription

// System services behind protocols. Business logic imports CoreSystemInterfaces
// (Foundation only); the app hands in the implementations from CoreSystem.
let settings: [SwiftSetting] = [
    .defaultIsolation(MainActor.self),
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .enableUpcomingFeature("InferIsolatedConformances"),
    .enableUpcomingFeature("MemberImportVisibility"),
]

let package = Package(
    name: "CoreSystem",
    platforms: [.iOS(.v26), .macCatalyst(.v26)],
    products: [
        .library(name: "CoreSystemInterfaces", targets: ["CoreSystemInterfaces"]),
        .library(name: "CoreSystem", targets: ["CoreSystem"]),
    ],
    dependencies: [
        .package(path: "../CoreUtilities"),
        .package(url: "https://github.com/devicekit/DeviceKit.git", from: "5.0.0"),
    ],
    targets: [
        .target(name: "CoreSystemInterfaces", swiftSettings: settings),
        .target(name: "CoreSystem", dependencies: ["CoreSystemInterfaces", .product(name: "CoreUtilities", package: "CoreUtilities"), .product(name: "DeviceKit", package: "DeviceKit")], swiftSettings: settings),
    ],
    swiftLanguageModes: [.v6]
)
