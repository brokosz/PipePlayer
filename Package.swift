// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PipePlayer",
    platforms: [
        .macOS(.v13)
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1")
    ],
    targets: [
        .executableTarget(
            name: "PipePlayer",
            dependencies: [.product(name: "Sparkle", package: "Sparkle")],
            path: "Sources/PipePlayer",
            // package_app.sh puts Sparkle.framework in Contents/Frameworks.
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        .testTarget(
            name: "PipePlayerTests",
            dependencies: ["PipePlayer"],
            path: "Tests/PipePlayerTests"
        )
    ]
)
