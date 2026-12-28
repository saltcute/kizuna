// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "KizunaCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "KizunaCore", targets: ["KizunaCore"]),
        .executable(name: "kizuna-sim", targets: ["kizuna-sim"]),
    ],
    targets: [
        .target(
            name: "KizunaCore",
            // Also in debug builds, which is what runs on a phone from Xcode: fitting a hand is about
            // 50 times slower without.
            swiftSettings: [.unsafeFlags(["-O"], .when(configuration: .debug))]),
        .executableTarget(name: "kizuna-sim", dependencies: ["KizunaCore"]),
        .testTarget(
            name: "KizunaCoreTests",
            dependencies: ["KizunaCore"],
            resources: [.copy("Fixtures")]
        ),
    ],
    swiftLanguageModes: [.v6]
)
