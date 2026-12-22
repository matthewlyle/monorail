// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "tinytunes",
    platforms: [.macOS(.v26)],
    targets: [
        .target(name: "CEngine"),
        .executableTarget(
            name: "tinytunes",
            dependencies: ["CEngine"],
            swiftSettings: [.defaultIsolation(MainActor.self)],
            linkerSettings: [.unsafeFlags(["-L../engine/target/release", "-ltinytunes"])]
        ),
    ]
)
