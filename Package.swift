// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TerminalHistory",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "THCore", targets: ["THCore"]),
        .executable(name: "th", targets: ["th"]),
    ],
    targets: [
        // fork/exec and signal handlers must be async-signal-safe, which Swift cannot promise.
        .target(name: "CTHPty"),
        .target(name: "THCore", dependencies: ["CTHPty"]),
        .executableTarget(name: "th", dependencies: ["THCore"]),
        .testTarget(name: "THCoreTests", dependencies: ["THCore", "th"]),
    ],
    swiftLanguageModes: [.v5]
)
