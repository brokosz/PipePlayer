// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PipePlayer",
    platforms: [
        .macOS(.v13), .iOS(.v18)
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1")
    ],
    targets: [
        // Everything both apps share: no AppKit, no UIKit.
        .target(name: "PipePlayerCore", path: "Sources/PipePlayerCore"),
        .executableTarget(
            name: "PipePlayer",
            dependencies: [
                "PipePlayerCore",
                .product(name: "Sparkle", package: "Sparkle", condition: .when(platforms: [.macOS])),
            ],
            path: "Sources/PipePlayer",
            // package_app.sh puts Sparkle.framework in Contents/Frameworks;
            // `swift run` finds it next to the binary.
            linkerSettings: [.unsafeFlags([
                "-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks",
                "-Xlinker", "-rpath", "-Xlinker", "@loader_path",
            ])]
        ),
        .testTarget(
            name: "PipePlayerTests",
            dependencies: ["PipePlayer", "PipePlayerCore"],
            path: "Tests/PipePlayerTests"
        )
    ]
)
