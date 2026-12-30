// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PipePlayer",
    platforms: [
        .macOS(.v13), .iOS(.v18)
    ],
    products: [
        .executable(name: "PipePlayer", targets: ["PipePlayerDirect"]),
        .library(name: "PipePlayerMac", targets: ["PipePlayer"]),
        .library(name: "PipePlayerMobile", targets: ["PipePlayerMobile"]),
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1")
    ],
    targets: [
        // Everything both apps share: no AppKit, no UIKit.
        .target(name: "PipePlayerCore", path: "Sources/PipePlayerCore"),
        // The iPhone and iPad app, wrapped by iOS/PipePlayer.xcodeproj. Its
        // screens are iOS only; the rest builds and is tested on the Mac.
        .target(name: "PipePlayerMobile", dependencies: ["PipePlayerCore"], path: "Sources/PipePlayerMobile"),
        // The Mac app, without a way to update itself. The Mac App Store build
        // in iOS/PipePlayer.xcodeproj wraps this.
        .target(name: "PipePlayer", dependencies: ["PipePlayerCore"], path: "Sources/PipePlayer"),
        // The Mac app from GitHub: the same, plus Sparkle.
        .executableTarget(
            name: "PipePlayerDirect",
            dependencies: [
                "PipePlayer",
                .product(name: "Sparkle", package: "Sparkle", condition: .when(platforms: [.macOS])),
            ],
            path: "Sources/PipePlayerDirect",
            // package_app.sh puts Sparkle.framework in Contents/Frameworks;
            // `swift run` finds it next to the binary.
            linkerSettings: [.unsafeFlags([
                "-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks",
                "-Xlinker", "-rpath", "-Xlinker", "@loader_path",
            ])]
        ),
        .testTarget(
            name: "PipePlayerTests",
            dependencies: ["PipePlayer", "PipePlayerDirect", "PipePlayerCore"],
            path: "Tests/PipePlayerTests"
        ),
        .testTarget(
            name: "PipePlayerMobileTests",
            dependencies: ["PipePlayerMobile", "PipePlayerCore"],
            path: "Tests/PipePlayerMobileTests"
        )
    ]
)
