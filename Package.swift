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
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.0")
    ],
    targets: [
        .target(name: "NarCore"),
        // The frozen XPC wire protocol stays at its sealed source path. It is compiled
        // into the renamed module without changing its Objective-C identity.
        .target(name: "NarUpdates", dependencies: [.product(name: "Sparkle", package: "Sparkle")], path: "Sources", exclude: ["NarApp", "NarCore", "NarCLI", "UpdateCredentialBroker"], sources: ["NarUpdates"]),
        .executableTarget(name: "NarApp", dependencies: ["NarCore", "NarUpdates"], linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]),
        .executableTarget(name: "NarCLI", dependencies: ["NarCore"]),
        .testTarget(name: "NarCoreTests", dependencies: ["NarCore"], resources: [.copy("Fixtures")]),
        .testTarget(name: "NarUpdatesTests", dependencies: ["NarUpdates"])
    ],
    swiftLanguageModes: [.v5]
)
