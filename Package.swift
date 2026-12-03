// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Nar",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "NarCore", targets: ["NarCore"]),
        .executable(name: "Nar", targets: ["NarApp"]),
        .executable(name: "nar-cli", targets: ["NarCLI"])
    ],
    targets: [
        .target(name: "NarCore"),
        .executableTarget(name: "NarApp", dependencies: ["NarCore"]),
        .executableTarget(name: "NarCLI", dependencies: ["NarCore"]),
        .testTarget(name: "NarCoreTests", dependencies: ["NarCore"], resources: [.copy("Fixtures")])
    ],
    swiftLanguageModes: [.v5]
)
