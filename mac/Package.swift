// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "PointerAI",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "PointerAI", targets: ["PointerAI"]),
        .library(name: "PointerCore", targets: ["PointerCore"]),
    ],
    targets: [
        // Platform-independent logic: behavior detection, privacy, server client.
        .target(name: "PointerCore"),
        // The macOS menu bar app: global cursor tracking, Accessibility reading, overlay bubble.
        .executableTarget(name: "PointerAI", dependencies: ["PointerCore"]),
        .testTarget(name: "PointerCoreTests", dependencies: ["PointerCore"]),
    ],
    swiftLanguageVersions: [.v5]
)
