// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PulseLab",
    platforms: [.macOS(.v15)],
    targets: [
        // Everything that isn't UI: device discovery and I/O, LED programs, the firmware's LED engine.
        .target(
            name: "PulseCore",
            resources: [.embedInCode("Resources/sdled.wasm")],
            linkerSettings: [.linkedFramework("JavaScriptCore")]
        ),
        .executableTarget(name: "PulseLab", dependencies: ["PulseCore"]),
        .testTarget(name: "PulseCoreTests", dependencies: ["PulseCore"]),
    ],
    swiftLanguageModes: [.v6]
)
