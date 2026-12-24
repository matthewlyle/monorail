// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "tinytunes",
    platforms: [.macOS(.v26)],
    dependencies: [.package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.1")],
    targets: [
        .target(name: "CEngine"),
        .executableTarget(
            name: "tinytunes",
            dependencies: ["CEngine", .product(name: "Sparkle", package: "Sparkle")],
            swiftSettings: [.defaultIsolation(MainActor.self)],
            linkerSettings: [.unsafeFlags(["-L../engine/target/release", "-ltinytunes", "-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
    ]
)
