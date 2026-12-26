// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "PhoneDeck",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "DeckCore"),
        .executableTarget(name: "PhoneDeck", dependencies: ["DeckCore"]),
        .executableTarget(name: "DevHarness", dependencies: ["DeckCore"]),
        .testTarget(name: "DeckCoreTests", dependencies: ["DeckCore"]),
    ]
)
