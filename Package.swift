// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "SkyAbove",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.0")
    ],
    targets: [
        .executableTarget(
            name: "SkyAbove",
            dependencies: [.product(name: "Sparkle", package: "Sparkle")],
            resources: [.process("Resources")],
            // SwiftPM puts Sparkle next to the unbundled executable for swift run.
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path"])]
        ),
        .testTarget(name: "SkyAboveTests", dependencies: ["SkyAbove"])
    ]
)
