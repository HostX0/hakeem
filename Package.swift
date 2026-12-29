// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Hakeem",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "CHakeem"),
        .target(name: "HakeemCore", dependencies: ["CHakeem"]),
        .executableTarget(name: "Hakeem", dependencies: ["HakeemCore", "CHakeem"]),
        .testTarget(name: "HakeemCoreTests", dependencies: ["HakeemCore"]),
    ]
)
